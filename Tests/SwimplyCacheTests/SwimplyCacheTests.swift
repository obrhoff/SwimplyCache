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
