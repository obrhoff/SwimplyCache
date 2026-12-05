import Foundation
import os
#if os(OSX)
import AppKit
#elseif os(iOS) || os(tvOS)
import UIKit
#endif

// MARK: - SwimplyCache

public final class SwimplyCache<T: Hashable & Sendable, S: Any>: @unchecked Sendable {
	private final class Store<Key: Hashable, Value: Any>: @unchecked Sendable {
		let value: Value
		let cost: Int
		let expiration: ContinuousClock.Instant?
		var prevKey: Key?
		var nextKey: Key?

		init(value: Value, cost: Int, expiration: ContinuousClock.Instant? = nil, prevKey: Key? = nil, nextKey: Key? = nil) {
			self.value = value
			self.cost = cost
			self.expiration = expiration
			self.prevKey = prevKey
			self.nextKey = nextKey
		}
	}

	public enum RemoveOperation {
		case all
		case key(key: T)
		case byLimit(countLimit: Int)
		case byCost(costLimit: Int)
		case expired
	}

	private let pressure: DispatchSourceMemoryPressure
	private var notificationTasks: [Task<Void, Never>]?
	private let lock: OSAllocatedUnfairLock = .init(initialState: ())
	private var storage: [T: Store<T, S>] = [:]
	private var rootKey: T?
	private var endKey: T?
	private var _totalCosts: Int = 0
	private var operationsSinceSweep: Int = 0

	/// Expired entries are swept at most once per this many `setValue` calls.
	static var sweepInterval: Int { 64 }

	public let countLimit: Int
	public let costLimit: Int
	public let defaultTTL: Duration?

	public var totalCosts: Int {
		lock.lock()
		defer { lock.unlock() }
		return _totalCosts
	}

	public var itemsCount: Int {
		lock.lock()
		defer { lock.unlock() }
		return storage.count
	}

	public init(countLimit: Int = .max, costLimit: Int = .max, defaultTTL: Duration? = nil) {
		self.pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.critical, .warning], queue: .main)
		self.countLimit = max(0, countLimit)
		self.costLimit = max(0, costLimit)
		self.defaultTTL = defaultTTL
		registerObservers()
	}

	deinit {
		removeAll()
		pressure.cancel()
		notificationTasks?.forEach { $0.cancel() }
		notificationTasks?.removeAll()
	}
}

private extension SwimplyCache {
	func registerObservers() {
		pressure.setEventHandler { [weak self] in
			self?.remove(.all)
		}
		pressure.resume()

		var notifications = [NSNotification.Name]()

		#if os(OSX)
		notifications += [NSWindow.didMiniaturizeNotification, NSApplication.didHideNotification]
		#elseif os(iOS) || os(tvOS)
		notifications += [UIApplication.didEnterBackgroundNotification]
		#endif

		notificationTasks = notifications.map { notificationName in
			Task { [weak self] in
				for await _ in NotificationCenter.default.notifications(named: notificationName, object: nil) {
					self?.remove(.all)
				}
			}
		}
	}

	func moveToEndLocked(_ key: T) {
		guard key != endKey, let store = storage[key] else { return }
		let prev = store.prevKey
		let next = store.nextKey
		if key == rootKey { rootKey = next }
		if let prev { storage[prev]?.nextKey = next }
		if let next { storage[next]?.prevKey = prev }
		if let endKey { storage[endKey]?.nextKey = key }
		store.prevKey = endKey
		store.nextKey = nil
		endKey = key
	}

	func get(forKey key: T) -> S? {
		lock.lock()
		defer { lock.unlock() }

		guard let store = storage[key] else {
			return nil
		}

		if let expiration = store.expiration, expiration <= ContinuousClock.now {
			removeKeyLocked(key)
			return nil
		}
		moveToEndLocked(key)
		return store.value
	}

	func insert(_ val: S, forKey key: T, cost: Int, expiration: ContinuousClock.Instant?) {
		lock.lock()
		defer { lock.unlock() }
		insertLocked(val, forKey: key, cost: cost, expiration: expiration)
		operationsSinceSweep += 1
		if operationsSinceSweep >= Self.sweepInterval {
			operationsSinceSweep = 0
			removeExpiredLocked()
		}
	}

	func removeKey(_ key: T) {
		lock.lock()
		defer { lock.unlock() }
		removeKeyLocked(key)
	}

	func removeAll() {
		lock.lock()
		defer { lock.unlock() }
		storage.removeAll()
		rootKey = nil
		endKey = nil
		_totalCosts = 0
	}

	func removeByLimit(_ countLimit: Int) {
		lock.lock()
		defer { lock.unlock() }
		removeByLimitLocked(countLimit)
	}

	func removeByCosts(_ costsLimit: Int) {
		lock.lock()
		defer { lock.unlock() }
		removeByCostsLocked(costsLimit)
	}

	func insertLocked(_ val: S, forKey key: T, cost: Int, expiration: ContinuousClock.Instant?) {
		removeKeyLocked(key)

		if rootKey == nil {
			rootKey = key
		}

		if let endKey {
			storage[endKey]?.nextKey = key
		}

		storage[key] = Store(value: val, cost: cost, expiration: expiration, prevKey: endKey)
		endKey = key
		_totalCosts += cost

		removeByLimitLocked(countLimit)
		removeByCostsLocked(costLimit)
	}

	func removeKeyLocked(_ key: T) {
		let removeValue = storage.removeValue(forKey: key)

		if key == rootKey {
			rootKey = removeValue?.nextKey
		}

		if key == endKey {
			endKey = removeValue?.prevKey
		}

		if let prevKey = removeValue?.prevKey {
			storage[prevKey]?.nextKey = removeValue?.nextKey
		}

		if let nextKey = removeValue?.nextKey {
			storage[nextKey]?.prevKey = removeValue?.prevKey
		}

		_totalCosts -= removeValue?.cost ?? 0
	}

	func removeByLimitLocked(_ countLimit: Int) {
		while storage.count > countLimit {
			guard let nextKey = rootKey else {
				break
			}

			removeKeyLocked(nextKey)
		}
	}

	func removeByCostsLocked(_ costsLimit: Int) {
		while _totalCosts > costsLimit {
			guard let nextKey = rootKey else {
				break
			}

			removeKeyLocked(nextKey)
		}
	}

	func removeExpiredLocked() {
		let now = ContinuousClock.now
		let expiredKeys = storage.compactMap { key, store in
			(store.expiration.map { $0 <= now } ?? false) ? key : nil
		}
		expiredKeys.forEach { removeKeyLocked($0) }
	}
}

public extension SwimplyCache {
	func value(forKey key: T) -> S? {
		get(forKey: key)
	}

	func setValue(_ val: S, forKey key: T, cost: Int = 0, ttl: Duration? = nil) {
		let effectiveTTL = ttl ?? defaultTTL
		let expiration = effectiveTTL.map { ContinuousClock.now + $0 }
		insert(val, forKey: key, cost: cost, expiration: expiration)
	}

	func remove(_ operation: RemoveOperation = .all) {
		lock.lock()
		defer { lock.unlock() }
		switch operation {
		case .all:
			storage.removeAll()
			rootKey = nil
			endKey = nil
			_totalCosts = 0

		case let .key(key):
			removeKeyLocked(key)

		case let .byLimit(countLimit):
			removeByLimitLocked(countLimit)

		case let .byCost(costLimit):
			removeByCostsLocked(costLimit)

		case .expired:
			removeExpiredLocked()
		}
	}
}
