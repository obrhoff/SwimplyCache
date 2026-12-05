import Foundation
import Testing
@testable import SwimplyCache

// MARK: - SwimplyCacheTests

final class SwimplyCacheTests {
	struct TestValue {
		let key: String
		let value: String
	}

	var cache: SwimplyCache<String, String>!

	var testValues: [TestValue] {
		(0 ..< 10000).map { TestValue(key: "Key-\($0)", value: "Value-\($0)") }
	}

	deinit {
		cache = nil
	}
}

extension SwimplyCacheTests {
	@Test
	func insert() {
		cache = SwimplyCache<String, String>()
		let testValue = "Insert String"

		cache.setValue(testValue, forKey: "TestKey")

		let storedValue = cache.value(forKey: "TestKey")
		#expect(testValue == storedValue)
		#expect(cache.itemsCount == 1)
	}

	@Test
	func `remove value`() {
		cache = SwimplyCache<String, String>()
		let testValue = "Insert String"
		cache.setValue(testValue, forKey: "TestKey")
		let storedValue = cache.value(forKey: "TestKey")

		#expect(storedValue != nil)
		cache.remove(.key(key: "TestKey"))

		let deleted = cache.value(forKey: "TestKey")
		#expect(deleted == nil)
		#expect(cache.itemsCount == 0)
	}

	@Test
	func `remove all`() throws {
		cache = SwimplyCache<String, String>()
		testValues.forEach { cache.setValue($0.value, forKey: $0.key) }

		#expect(cache.itemsCount == 10000)
		cache.remove(.all)
		#expect(cache.itemsCount == 0)

		let deletedValue = try cache.value(forKey: #require(testValues.first?.key))
		#expect(deletedValue == nil)
	}

	@Test
	func `remove randomized`() {
		cache = SwimplyCache<String, String>()
		let testValues = testValues
		let randomizedValues = testValues.shuffled()

		testValues.forEach { cache.setValue($0.value, forKey: $0.key) }
		#expect(cache.itemsCount == 10000)

		randomizedValues.forEach { cache.remove(.key(key: $0.key)) }

		#expect(cache.itemsCount == 0)
		#expect(cache.totalCosts == 0)
	}

	@Test
	func `remove count`() {
		cache = SwimplyCache<String, String>()
		testValues.forEach { cache.setValue($0.value, forKey: $0.key) }

		cache.remove(.byLimit(countLimit: 20))
		#expect(cache.itemsCount == 20)
	}

	@Test
	func `remove costs`() {
		cache = SwimplyCache<String, String>()
		testValues.forEach { cache.setValue($0.value, forKey: $0.key, cost: 10) }

		#expect(cache.totalCosts == (10000 * 10))
		cache.remove(.byCost(costLimit: 50))
		#expect(cache.totalCosts == 50)
	}

	@Test
	func `lru cache`() throws {
		cache = SwimplyCache<String, String>()
		testValues.forEach { cache.setValue($0.value, forKey: $0.key, cost: 10) }

		let lruValue = try #require(testValues.first)
		cache.setValue(lruValue.value, forKey: lruValue.key)
		cache.remove(.byLimit(countLimit: 1))

		let stored = cache.value(forKey: lruValue.key)

		#expect(cache.itemsCount == 1)
		#expect(stored == lruValue.value)
	}

	@Test
	func `keep count`() {
		cache = SwimplyCache<String, String>(countLimit: 50)
		testValues.forEach { cache.setValue($0.value, forKey: $0.key) }
		#expect(cache.itemsCount == 50)
	}

	@Test
	func `keep costs`() {
		cache = SwimplyCache<String, String>(costLimit: 50)
		testValues.forEach { cache.setValue($0.value, forKey: $0.key, cost: 10) }
		#expect(cache.totalCosts == 50)
	}

	@Test
	func `TTL expires on read`() {
		cache = SwimplyCache<String, String>()
		cache.setValue("Value", forKey: "TestKey", ttl: .milliseconds(50))

		#expect(cache.value(forKey: "TestKey") == "Value")

		Thread.sleep(forTimeInterval: 0.1)

		#expect(cache.value(forKey: "TestKey") == nil)
		#expect(cache.itemsCount == 0)
	}

	@Test
	func `TTL not yet expired`() {
		cache = SwimplyCache<String, String>()
		cache.setValue("Value", forKey: "TestKey", ttl: .seconds(60))

		#expect(cache.value(forKey: "TestKey") == "Value")
	}

	@Test
	func `no TTL never expires`() {
		cache = SwimplyCache<String, String>()
		cache.setValue("Value", forKey: "TestKey")

		Thread.sleep(forTimeInterval: 0.1)

		#expect(cache.value(forKey: "TestKey") == "Value")
	}

	@Test
	func `default TTL applies`() {
		cache = SwimplyCache<String, String>(defaultTTL: .milliseconds(50))
		cache.setValue("Value", forKey: "TestKey")

		Thread.sleep(forTimeInterval: 0.1)

		#expect(cache.value(forKey: "TestKey") == nil)
	}

	@Test
	func `per item TTL overrides default`() {
		cache = SwimplyCache<String, String>(defaultTTL: .milliseconds(50))
		cache.setValue("Value", forKey: "TestKey", ttl: .seconds(60))

		Thread.sleep(forTimeInterval: 0.1)

		#expect(cache.value(forKey: "TestKey") == "Value")
	}

	@Test
	func `remove expired`() {
		cache = SwimplyCache<String, String>()
		cache.setValue("Expired", forKey: "Short", cost: 10, ttl: .milliseconds(50))
		cache.setValue("Alive", forKey: "Long", cost: 5, ttl: .seconds(60))
		cache.setValue("Forever", forKey: "None", cost: 3)

		Thread.sleep(forTimeInterval: 0.1)
		cache.remove(.expired)

		#expect(cache.value(forKey: "Short") == nil)
		#expect(cache.value(forKey: "Long") == "Alive")
		#expect(cache.value(forKey: "None") == "Forever")
		#expect(cache.itemsCount == 2)
		#expect(cache.totalCosts == 8)
	}

	@Test
	func `access does not reset TTL`() {
		cache = SwimplyCache<String, String>()
		cache.setValue("Value", forKey: "TestKey", ttl: .milliseconds(80))

		// Touch the entry to trigger the LRU re-insert; the deadline must be preserved.
		#expect(cache.value(forKey: "TestKey") == "Value")

		Thread.sleep(forTimeInterval: 0.15)

		#expect(cache.value(forKey: "TestKey") == nil)
	}
}

extension SwimplyCacheTests {
	@Test
	func `total costs can be read while writing`() async {
		let cache = SwimplyCache<Int, Int>()
		await withTaskGroup(of: Void.self) { group in
			group.addTask {
				for index in 0 ..< 5000 {
					cache.setValue(index, forKey: index % 50, cost: 1)
				}
			}
			for _ in 0 ..< 4 {
				group.addTask {
					for _ in 0 ..< 5000 {
						let costs = cache.totalCosts
						#expect(costs >= 0 && costs <= 50)
					}
				}
			}
		}
		#expect(cache.totalCosts == 50)
	}

	@Test
	func `reads keep LRU order and cost accounting`() {
		cache = SwimplyCache<String, String>(countLimit: 3)
		cache.setValue("A", forKey: "a", cost: 1)
		cache.setValue("B", forKey: "b", cost: 2)
		cache.setValue("C", forKey: "c", cost: 4)

		#expect(cache.value(forKey: "a") == "A")
		#expect(cache.value(forKey: "a") == "A")
		#expect(cache.totalCosts == 7)
		#expect(cache.itemsCount == 3)

		cache.setValue("D", forKey: "d", cost: 8)

		#expect(cache.value(forKey: "b") == nil)
		#expect(cache.value(forKey: "a") == "A")
		#expect(cache.value(forKey: "c") == "C")
		#expect(cache.value(forKey: "d") == "D")
		#expect(cache.totalCosts == 13)

		_ = cache.value(forKey: "a")
		cache.setValue("E", forKey: "e", cost: 16)
		#expect(cache.value(forKey: "c") == nil)
		#expect(cache.totalCosts == 25)
	}

	@Test
	func `expired entries are swept without being read`() async throws {
		cache = SwimplyCache<String, String>()
		for index in 0 ..< 10 {
			cache.setValue("Value", forKey: "Expired-\(index)", cost: 1, ttl: .milliseconds(1))
		}
		cache.setValue("Value", forKey: "Alive")
		try await Task.sleep(for: .milliseconds(50))
		#expect(cache.itemsCount == 11)

		for index in 0 ..< SwimplyCache<String, String>.sweepInterval {
			cache.setValue("Value", forKey: "Filler-\(index)")
		}

		#expect(cache.itemsCount == 1 + SwimplyCache<String, String>.sweepInterval)
		#expect(cache.totalCosts == 0)
		#expect(cache.value(forKey: "Alive") == "Value")
	}
}
