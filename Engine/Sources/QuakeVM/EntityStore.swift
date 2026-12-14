// SPDX-License-Identifier: GPL-2.0-or-later
// Allocation follows id Software's WinQuake pr_edict.c (ED_Alloc, ED_Free) and server.h (edict_t).

import QuakeFoundation

/// Every edict's QuakeC fields, stored back to back with the same number of words per entity.
///
/// This is the only place that turns an entity and a field offset into a word index, and the
/// only place that encodes or resolves the field pointers made by the `address` instruction.
///
/// The store holds the world (entity 0), then one entity for each client slot, then the entities the level
/// and the game allocate. Each entity is `wordsPerEntity` 32-bit words, and a field is a word offset within
/// them. Alongside the words it keeps, for every entity, whether it is free and when it was freed, which
/// ``allocate(at:)`` uses to decide when a slot may be reused. The virtual machine owns one store as
/// `machine.entities`.
///
/// The store grows as entities are allocated, up to the capacity it was made with. That comes from the profile
/// the level runs under: WinQuake's 600 for classic, vkQuake's 32,000 for extended.
///
/// ```swift
/// let monster = try machine.entities.allocate(at: time)
/// machine.entities[monster, fields.health] = 100
/// machine.entities.markFree(monster, at: time)
/// ```
public struct EntityStore: Sendable {
    /// WinQuake's `MAX_EDICTS` (`quakedef.h`), the most entities a level can have under the classic profile: 600.
    ///
    /// A store made without a capacity uses it. The limit of a particular store is the instance property of the
    /// same name.
    public static let capacity = EngineProfile.classic.limits.entities.capacity

    /// The most entities this store can hold, counting the world and the client slots.
    ///
    /// It is the `MAX_EDICTS` of the profile the store was made for: 600 for classic, and for extended vkQuake's
    /// `max_edicts` at its ceiling of 32,000. ``allocate(at:)`` fails once the store holds this many and none can
    /// be reused.
    public let capacity: Int

    /// WinQuake relaxes reuse for edicts freed in the first two seconds of a level.
    static let earlyReuseTime: Float = 2

    /// Otherwise a freed edict waits half a second so clients see it removed first.
    static let reuseDelay: Float = 0.5

    /// The number of 32-bit words in each entity: the size of the program's entity fields.
    public let wordsPerEntity: Int

    /// The world and the client slots, which `allocate` never hands out.
    public let reservedCount: Int

    /// The fields of every entity, back to back: entity `n` starts at word `n * wordsPerEntity`.
    private var words: [UInt32]

    /// Whether each entity is free, by entity number.
    private var freeFlags: [Bool]

    /// The time at which each entity was freed, by entity number; 0 for one that never was.
    private var freeTimes: [Float]

    /// Creates a store holding the world and `clientSlots` player entities, all in use and zeroed.
    ///
    /// - Parameters:
    ///   - wordsPerEntity: The number of words in each entity.
    ///   - clientSlots: The number of player slots to reserve after the world.
    ///   - capacity: The most entities the store can hold, the world and the player slots included. The
    ///     virtual machine passes its limits' value; the default is the classic profile's.
    init(wordsPerEntity: Int, clientSlots: Int, capacity: Int = EntityStore.capacity) {
        self.wordsPerEntity = wordsPerEntity
        self.capacity = capacity
        reservedCount = clientSlots + 1
        words = Array(repeating: 0, count: wordsPerEntity * reservedCount)
        freeFlags = Array(repeating: false, count: reservedCount)
        freeTimes = Array(repeating: 0, count: reservedCount)
    }

    /// WinQuake's `sv.num_edicts`: entities allocated so far, free or not.
    public var count: Int { freeFlags.count }

    /// Every allocated entity, free or not, from the world up.
    ///
    /// - Complexity: O(*n*), where *n* is ``count``.
    public var ids: [EntityID] { (0..<count).map(EntityID.init) }

    /// Returns `true` if `entity` names an allocated edict, free or not; otherwise, `false`.
    ///
    /// - Parameter entity: The entity to look up.
    /// - Returns: Whether the entity's number is below ``count``.
    public func contains(_ entity: EntityID) -> Bool { (0..<count).contains(entity.index) }

    /// Returns `true` if the edict is free; otherwise, `false`.
    ///
    /// Numbers past the allocated edicts count as free.
    ///
    /// - Parameter entity: The entity to look up.
    /// - Returns: Whether the entity is free.
    public func isFree(_ entity: EntityID) -> Bool { contains(entity) ? freeFlags[entity.index] : true }

    /// Returns the time at which an edict was freed.
    ///
    /// - Parameter entity: The entity to look up.
    /// - Returns: The time recorded when the entity was last freed, or zero for numbers past the allocated
    ///   edicts and for an edict that was never given a time.
    public func freeTime(of entity: EntityID) -> Float { contains(entity) ? freeTimes[entity.index] : 0 }

    /// Returns `entity` after checking that it names an allocated edict.
    ///
    /// Use it on an entity number read from QuakeC, which can hold any value.
    ///
    /// ```swift
    /// let entity = try machine.entities.validated(machine.globals.argument(0))
    /// ```
    ///
    /// - Parameter entity: The entity to check.
    /// - Returns: `entity`, unchanged.
    /// - Throws: `invalidEntity` when the number is outside the allocated edicts.
    public func validated(_ entity: EntityID) throws(VirtualMachineError.Fault) -> EntityID {
        guard contains(entity) else { throw .invalidEntity(entity.index) }
        return entity
    }

    // MARK: Typed fields

    /// Accesses the value of a typed field of an entity.
    ///
    /// The field's offset must lie within the entity, and the entity must be allocated; the subscript
    /// doesn't check either, because the program's fields are resolved when it loads.
    ///
    /// ```swift
    /// machine.entities[entity, fields.health] = 100
    /// let origin = machine.entities[entity, fields.origin]
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to read or write.
    ///   - field: The field, typed by the Swift type that its QuakeC definition can be read as.
    /// - Returns: The field's value.
    public subscript<Value: ProgramValue>(entity: EntityID, field: EntityField<Value>) -> Value {
        get { Value.read(from: words, at: wordIndex(entity, field.offset)) }
        set { newValue.write(to: &words, at: wordIndex(entity, field.offset)) }
    }

    /// Returns the value of a field chosen at run time, typed by its definition.
    ///
    /// - Parameters:
    ///   - definition: The field's definition, which gives its type and offset.
    ///   - entity: The entity to read.
    /// - Returns: The field's value, read as the definition's type.
    public func value(of definition: FieldDefinition, for entity: EntityID) -> QuakeCValue {
        QuakeCValue.read(definition.type, from: words, at: wordIndex(entity, definition.offset))
    }

    /// Stores a value in a field chosen at run time.
    ///
    /// - Parameters:
    ///   - value: The value to store; its type should match the definition's.
    ///   - definition: The field's definition, which gives its offset.
    ///   - entity: The entity to change.
    public mutating func setValue(_ value: QuakeCValue, of definition: FieldDefinition, for entity: EntityID) {
        value.write(to: &words, at: wordIndex(entity, definition.offset))
    }

    // MARK: Untyped access for the interpreter

    /// Returns `count` words of a field whose offset came from QuakeC.
    ///
    /// - Parameters:
    ///   - entity: The entity to read.
    ///   - fieldOffset: The offset of the first word within the entity, in words.
    ///   - count: The number of words to read: 1 for a scalar, 3 for a vector.
    /// - Returns: The words, in order.
    /// - Throws: `invalidEntity` when `entity` isn't allocated, and `invalidField` when the words don't
    ///   all lie within the entity.
    func loadWords(of entity: EntityID, fieldOffset: Int, count: Int) throws(VirtualMachineError.Fault) -> [UInt32] {
        let start = try checkedWordIndex(entity, fieldOffset, count: count)
        return Array(words[start..<start + count])
    }

    /// Returns a pointer to one field of one entity, as the `address` instruction makes it.
    ///
    /// A pointer is the word's index in the whole store plus one, so that zero is never valid.
    /// ``store(_:through:)`` resolves it again.
    ///
    /// - Parameters:
    ///   - entity: The entity the field belongs to.
    ///   - fieldOffset: The field's offset within the entity, in words.
    /// - Returns: The pointer, as the word QuakeC memory holds.
    /// - Throws: `invalidEntity` when `entity` isn't allocated, and `invalidField` when `fieldOffset` lies
    ///   outside the entity.
    func pointer(to entity: EntityID, fieldOffset: Int) throws(VirtualMachineError.Fault) -> UInt32 {
        UInt32(try checkedWordIndex(entity, fieldOffset, count: 1) + 1)
    }

    /// Stores words through a pointer and reports which entity and field they landed in.
    ///
    /// The words must all fall inside one entity.
    ///
    /// - Parameters:
    ///   - values: The words to store: 1 for a scalar, 3 for a vector.
    ///   - pointer: A pointer made by ``pointer(to:fieldOffset:)``.
    /// - Returns: The entity written, and the offset of the first word written within it.
    /// - Throws: `invalidPointer` when the pointer is zero, lies outside the store, or the words would
    ///   run past the end of the entity.
    mutating func store(
        _ values: some Collection<UInt32>, through pointer: UInt32
    ) throws(VirtualMachineError.Fault) -> (entity: EntityID, fieldOffset: Int) {
        let index = Int(pointer) - 1
        guard index >= 0, index + values.count <= words.count,
            index % wordsPerEntity + values.count <= wordsPerEntity
        else { throw .invalidPointer(pointer) }
        words.replaceSubrange(index..<index + values.count, with: values)
        return (EntityID(index / wordsPerEntity), index % wordsPerEntity)
    }

    // MARK: Allocation

    /// Returns an entity to use, as `ED_Alloc` does.
    ///
    /// It is the first free edict after the client slots that has been free long enough, or a new one. The
    /// edict comes back zeroed and in use.
    ///
    /// A free edict is reused if it was freed before ``earlyReuseTime`` or more than ``reuseDelay`` ago.
    ///
    /// - Parameter time: The current game time, in seconds.
    /// - Returns: The new entity.
    /// - Throws: `noFreeEntities` when no edict can be reused and the store already holds ``capacity``.
    mutating func allocate(at time: Float) throws(VirtualMachineError.Fault) -> EntityID {
        let reusable = (reservedCount..<count).first { index in
            freeFlags[index]
                && (freeTimes[index] < Self.earlyReuseTime || time - freeTimes[index] > Self.reuseDelay)
        }
        if let reusable {
            clear(EntityID(reusable))
            return EntityID(reusable)
        }
        guard count < capacity else { throw .noFreeEntities }
        words.append(contentsOf: repeatElement(0, count: wordsPerEntity))
        freeFlags.append(false)
        freeTimes.append(0)
        return EntityID(count - 1)
    }

    /// Sets `sv.num_edicts`, as loading a saved game does: added edicts are zeroed and in use.
    ///
    /// Edicts above the new count are dropped.
    ///
    /// - Parameter newCount: The number of edicts to hold, counting the world and the client slots.
    mutating func setCount(_ newCount: Int) {
        if newCount < count {
            words.removeLast((count - newCount) * wordsPerEntity)
            freeFlags.removeLast(count - newCount)
            freeTimes.removeLast(count - newCount)
        } else if newCount > count {
            words += repeatElement(0, count: (newCount - count) * wordsPerEntity)
            freeTimes += repeatElement(0, count: newCount - count)
            freeFlags += repeatElement(false, count: newCount - count)
        }
    }

    /// Zeroes every field of an edict and marks it in use, as WinQuake's `ED_ClearEdict` does.
    ///
    /// - Parameter entity: The allocated entity to clear.
    public mutating func clear(_ entity: EntityID) {
        let start = wordIndex(entity, 0)
        words.replaceSubrange(start..<start + wordsPerEntity, with: repeatElement(0, count: wordsPerEntity))
        freeFlags[entity.index] = false
    }

    /// Marks an edict free.
    ///
    /// `time` is recorded for reuse, unless `nil` (as when an entity block in a map has no fields at all,
    /// which WinQuake frees without stamping a time).
    ///
    /// The fields keep their values until the edict is reused.
    ///
    /// - Parameters:
    ///   - entity: The allocated entity to free.
    ///   - time: The game time to record, in seconds, or `nil` to leave the recorded time as it was.
    mutating func markFree(_ entity: EntityID, at time: Float?) {
        freeFlags[entity.index] = true
        if let time { freeTimes[entity.index] = time }
    }

    /// Returns the index in ``words`` of one word of one entity, without checking it.
    ///
    /// - Parameters:
    ///   - entity: The entity.
    ///   - fieldOffset: The word's offset within the entity.
    /// - Returns: `entity.index * wordsPerEntity + fieldOffset`.
    private func wordIndex(_ entity: EntityID, _ fieldOffset: Int) -> Int {
        entity.index * wordsPerEntity + fieldOffset
    }

    /// Returns the index in ``words`` of a run of words of one entity, after checking that they exist.
    ///
    /// - Parameters:
    ///   - entity: The entity.
    ///   - fieldOffset: The offset of the first word within the entity.
    ///   - count: The number of words in the run.
    /// - Returns: The index of the first word.
    /// - Throws: `invalidEntity` when `entity` isn't allocated, and `invalidField` when the run doesn't lie
    ///   within the entity.
    private func checkedWordIndex(
        _ entity: EntityID, _ fieldOffset: Int, count: Int
    ) throws(VirtualMachineError.Fault) -> Int {
        guard contains(entity) else { throw .invalidEntity(entity.index) }
        guard fieldOffset >= 0, fieldOffset + count <= wordsPerEntity else { throw .invalidField(fieldOffset) }
        return wordIndex(entity, fieldOffset)
    }
}
