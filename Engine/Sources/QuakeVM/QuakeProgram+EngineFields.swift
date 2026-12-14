// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's pr_edict.c (extrafields, PR_MergeEngineFieldDefs).
import QuakeFoundation

extension QuakeProgram {
    /// The fields vkQuake defines for mappers when the progs do not, in its order: a map can set `alpha` or
    /// `scale` on any entity without QuakeC changes (ledger L02).
    static let engineFields: [(name: String, type: QuakeCType)] = [
        ("alpha", .float), ("scale", .float), ("emiteffectnum", .float), ("traileffectnum", .float),
        ("tag_entity", .float), ("tag_index", .float), ("modelflags", .float), ("colormod", .vector),
    ]

    /// Returns the program as `profile` loads it.
    ///
    /// Under the extended profile this is the program with vkQuake's engine fields appended after the progs'
    /// own, so a map can set them without QuakeC changes. Under the classic profile the program is unchanged.
    ///
    /// ```swift
    /// let extended = program.adapted(to: .extended)
    /// ```
    ///
    /// - Parameter profile: The engine profile the program is loaded under.
    /// - Returns: The program to run.
    public func adapted(to profile: EngineProfile) -> QuakeProgram {
        guard profile.follows(.engineFieldDefinitions) else { return self }
        var program = self
        program.mergeEngineFields()
        return program
    }

    /// Adds the engine's fields that the program doesn't define, as `PR_MergeEngineFieldDefs` does.
    ///
    /// Each missing field goes at the end of the entity, a vector with its three `_x`, `_y` and `_z` floats,
    /// and the entity grows to hold them.
    mutating func mergeEngineFields() {
        for (name, type) in Self.engineFields where fieldsByName[name] == nil {
            let offset = wordsPerEntity
            var added = [Definition(name: name, type: type, offset: offset, isSaved: false)]
            if type == .vector {
                added += zip(["x", "y", "z"], 0...).map { axis, index in
                    Definition(name: "\(name)_\(axis)", type: .float, offset: offset + index, isSaved: true)
                }
            }
            for definition in added where fieldsByName[definition.name] == nil {
                fieldsByName[definition.name] = definition
            }
            fieldDefinitions += added
            wordsPerEntity += type == .vector ? 3 : 1
        }
    }
}
