// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's search path as approved in D-29: stacked games, the `game` command's arguments, loose-file mods,
// `quoth` as hipnotic and the 2,048-entry pack limit (2.0 chunk 12.1).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("Stacked game folders")
struct GameFileSystemStackTests {
    private typealias Install = TemporaryInstall

    private static func pack(count: Int) -> Data {
        var file = ByteBuilder()
        file.append(signature: "PACK")
        file.append(Int32(12))
        file.append(Int32(count * 64))
        for index in 0..<count {
            file.append("f\(index)", paddedTo: 56)
            file.append(Int32(12))
            file.append(Int32(0))
        }
        return file.data
    }

    @Test("The last stacked folder is searched first and is the game directory; id1 and repeats are left out")
    func stackOrder() throws {
        let install = Install()
        try install.write("base", to: "id1/shared.cfg")
        try install.write("a", to: "quoth/shared.cfg")
        try install.write("a", to: "quoth/only-a.cfg")
        try install.write("b", to: "mymod/shared.cfg")
        let files = try GameFileSystem(directory: install.root, game: "quoth;id1;mymod;QUOTH")
        #expect(files.gameNames == ["quoth", "mymod"])
        #expect(files.gameDescription == "quoth;mymod")
        #expect(files.directory.lastPathComponent == "mymod")
        #expect(try files.file("shared.cfg").contents == Data("b".utf8))
        #expect(try files.file("only-a.cfg").folder == "quoth")
        #expect(try GameFileSystem(directory: install.root, game: nil).gameDescription == "id1")
    }

    @Test("A folder named quoth plays by hipnotic's rules; the first searched pack folder decides")
    func quothIsHipnotic() throws {
        let install = Install()
        for name in ["id1", "quoth", "rogue", "mymod"] { try install.folder(name) }
        #expect(try GameFileSystem(directory: install.root, game: "quoth").missionPack == .hipnotic)
        #expect(try GameFileSystem(directory: install.root, game: "quoth;mymod").missionPack == .hipnotic)
        #expect(try GameFileSystem(directory: install.root, game: "quoth;rogue").missionPack == .rogue)
        #expect(try GameFileSystem(directory: install.root, game: "mymod").missionPack == nil)
    }

    @Test("The game command stacks dash arguments beneath the others and refuses paths")
    func commandArguments() {
        #expect(GameFileSystem.gameNames(fromCommandArguments: ["mymod", "-quoth"]) == ["quoth", "mymod"])
        #expect(GameFileSystem.gameNames(fromCommandArguments: ["id1"]) == [])
        #expect(GameFileSystem.gameNames(fromCommandArguments: [""]) == [])
        for bad in ["../id1", "a/b", "a;b", "c:", "."] {
            #expect(GameFileSystem.gameNames(fromCommandArguments: [bad]) == nil, "\(bad)")
        }
    }

    @Test("Folders with a pack, a progs, a csprogs or a maps folder are games; others and .app bundles are not")
    func listsLooseMods() throws {
        let install = Install()
        try install.write("x", to: "id1/pak0.pak")
        try install.write("x", to: "packed/pak0.pak")
        try install.write("x", to: "loose/progs.dat")
        try install.write("x", to: "client/csprogs.dat")
        try install.write("x", to: "maponly/maps/start.bsp")
        try install.write("x", to: "notes/readme.txt")
        try install.write("x", to: "Game.app/progs.dat")
        try install.folder("progsfolder/progs.dat")
        #expect(GameFileSystem.games(in: install.root) == ["id1", "client", "loose", "maponly", "packed"])
    }

    @Test("A pack of more than 2,048 files is refused, as in WinQuake and vkQuake")
    func packLimit() throws {
        #expect(try PackFile(data: Self.pack(count: 2048), name: "full.pak").paths.count == 2048)
        #expect(throws: MalformedDataError.self) { try PackFile(data: Self.pack(count: 2049), name: "over.pak") }
    }

    @Test("A loose file may link outside the folder, as fopen follows it; the path itself may not leave")
    func followsLinks() throws {
        let install = Install()
        try install.write("outside", to: "elsewhere/track02.wav")
        try install.folder("id1/music")
        try FileManager.default.createSymbolicLink(
            at: install.root.appending(path: "id1/music/track02.wav"),
            withDestinationURL: install.root.appending(path: "elsewhere/track02.wav"))
        let files = try GameFileSystem(directory: install.root)
        #expect(try files.file("music/track02.wav").contents == Data("outside".utf8))
        #expect(files.looseFileURL("../elsewhere/track02.wav") == nil)
        #expect(files.looseFileURL("music") == nil, "A folder is not a file")
    }
}
