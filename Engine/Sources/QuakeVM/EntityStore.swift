// SPDX-License-Identifier: GPL-2.0-or-later
// Allocation follows id Software's WinQuake pr_edict.c (ED_Alloc, ED_Free) and server.h (edict_t).

import QuakeFoundation

/// Every edict's QuakeC fields, stored back to back with the same number of words per entity.
///
/// This is the only place that turns an entity and a field offset into a word index, and the
/// only place that encodes or resolves the field pointers made by the `address` instruction.
public struct EntityStore: Sendable {
    /// WinQuake's `MAX_EDICTS`, the classic capacity.
    public static let capacity = EngineProfile.classic.limits.entities.capacity
    /// `MAX_EDICTS` of the profile the store was made for (vkQuake's `max_edicts` at its 32,000 ceiling).
    public let capacity: Int
    /// WinQuake relaxes reuse for edicts freed in the first two seconds of a level.
    static let earlyReuseTime: Float = 2
    /// Otherwise a freed edict waits half a second so clients see it removed first.
    static let reuseDelay: Float = 0.5

    public let wordsPerEntity: Int
    /// The world and the client slots, which `allocate` never hands out.
    public let reservedCount: Int
    private var words: [UInt32]
    private var freeFlags: [Bool]
    private var freeTimes: [Float]

    /// A store holding the world and `clientSlots` player entities, all in use and zeroed.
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
    public var ids: [EntityID] { (0..<count).map(EntityID.init) }

    public func contains(_ entity: EntityID) -> Bool { (0..<count).contains(entity.index) }
    /// Whether an edict is free; numbers past the allocated edicts count as free.
    public func isFree(_ entity: EntityID) -> Bool { contains(entity) ? freeFlags[entity.index] : true }
    /// When an edict was freed; zero for numbers past the allocated edicts.
    public func freeTime(of entity: EntityID) -> Float { contains(entity) ? freeTimes[entity.index] : 0 }

    /// Checks that an entity number read from QuakeC names an allocated edict.
    public func validated(_ entity: EntityID) throws(VirtualMachineError.Fault) -> EntityID {
        guard contains(entity) else { throw .invalidEntity(entity.index) }
        return entity
    }

    // MARK: Typed fields

    public subscript<Value: ProgramValue>(entity: EntityID, field: EntityField<Value>) -> Value {
        get { Value.read(from: words, at: wordIndex(entity, field.offset)) }
        set { newValue.write(to: &words, at: wordIndex(entity, field.offset)) }
    }

    /// The value of a field chosen at run time, typed by its definition.
    public func value(of definition: FieldDefinition, for entity: EntityID) -> QuakeCValue {
        QuakeCValue.read(definition.type, from: words, at: wordIndex(entity, definition.offset))
    }

    public mutating func setValue(_ value: QuakeCValue, of definition: FieldDefinition, for entity: EntityID) {
        value.write(to: &words, at: wordIndex(entity, definition.offset))
    }

    // MARK: Untyped access for the interpreter

    /// Reads `count` words of a field whose offset came from QuakeC.
    func loadWords(of entity: EntityID, fieldOffset: Int, count: Int) throws(VirtualMachineError.Fault) -> [UInt32] {
        let start = try checkedWordIndex(entity, fieldOffset, count: count)
        return Array(words[start..<start + count])
    }

    /// Encodes a pointer to one field of one entity. Pointers are one-based so zero is never valid.
    func pointer(to entity: EntityID, fieldOffset: Int) throws(VirtualMachineError.Fault) -> UInt32 {
        UInt32(try checkedWordIndex(entity, fieldOffset, count: 1) + 1)
    }

    /// Stores words through a pointer and reports which entity and field they landed in.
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

    /// WinQuake's `ED_Alloc`: reuses the first free edict after the client slots that has been
    /// free long enough, otherwise adds one. The edict comes back zeroed and in use.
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

    /// WinQuake's `ED_ClearEdict`: zero every field and mark the edict in use.
    public mutating func clear(_ entity: EntityID) {
        let start = wordIndex(entity, 0)
        words.replaceSubrange(start..<start + wordsPerEntity, with: repeatElement(0, count: wordsPerEntity))
        freeFlags[entity.index] = false
    }

    /// Marks an edict free. `time` is recorded for reuse, unless `nil` (as when an entity block
    /// in a map has no fields at all, which WinQuake frees without stamping a time).
    mutating func markFree(_ entity: EntityID, at time: Float?) {
        freeFlags[entity.index] = true
        if let time { freeTimes[entity.index] = time }
    }

    private func wordIndex(_ entity: EntityID, _ fieldOffset: Int) -> Int {
        entity.index * wordsPerEntity + fieldOffset
    }

    private func checkedWordIndex(
        _ entity: EntityID, _ fieldOffset: Int, count: Int
    ) throws(VirtualMachineError.Fault) -> Int {
        guard contains(entity) else { throw .invalidEntity(entity.index) }
        guard fieldOffset >= 0, fieldOffset + count <= wordsPerEntity else { throw .invalidField(fieldOffset) }
        return wordIndex(entity, fieldOffset)
    }
}
