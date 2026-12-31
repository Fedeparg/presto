import Carbon
import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

/// Los atajos con signos, en distribuciones que los tienen en sitios distintos. Lee las que trae el
/// sistema sin cambiar la que esté puesta.
@MainActor
@Suite struct KeyboardLayoutTests {
    private struct Key: Hashable { let code: UInt16, needsShift: Bool }

    /// Qué tecla escribe cada carácter, sola o con Mayúsculas.
    private static func keys(_ layout: String) throws -> [String: Key] {
        let filter = [kTISPropertyInputSourceID as String: layout] as CFDictionary
        let sources = try #require(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        let property = try #require(TISGetInputSourceProperty(try #require(sources.first), kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var found: [String: Key] = [:]
        for needsShift in [true, false] {
            // Las de letras y signos, sin el teclado numérico.
            for code in UInt16(0)...50 {
                var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
                let status = data.withUnsafeBytes { bytes in
                    UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDown), needsShift ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &characters)
                }
                if status == noErr, length > 0 { found[String(utf16CodeUnits: characters, count: length)] = Key(code: code, needsShift: needsShift) }
            }
        }
        return found
    }

    @Test func spanish() throws {
        let keys = try Self.keys("com.apple.keylayout.Spanish-ISO")
        #expect(keys["+"] == Key(code: 30, needsShift: false), "⌘+ se teclea sin Mayúsculas")
        #expect(keys["-"] == Key(code: 44, needsShift: false))
        // Por esto `TextSizeAlternateKey` mira si Mayúsculas estaba pulsada.
        #expect(keys["0"] == Key(code: 29, needsShift: false) && keys["="] == Key(code: 29, needsShift: true))
        // Los corchetes necesitan ⌥: el sistema los cambia por otra tecla en los menús (⌘ñ y ⌘´).
        #expect(keys["["] == nil && keys["]"] == nil)
    }

    @Test func american() throws {
        let keys = try Self.keys("com.apple.keylayout.US")
        #expect(keys["="] == Key(code: 24, needsShift: false) && keys["+"] == Key(code: 24, needsShift: true), "⌘= es la tecla del «+»")
        #expect(keys["-"] == Key(code: 27, needsShift: false))
    }

    /// Las letras y cifras de los menús salen con una sola tecla, sin ⌥ ni Mayúsculas, en las dos.
    @Test(arguments: ["Spanish-ISO", "US"])
    func lettersAndDigitsNeedNoModifier(_ name: String) throws {
        let keys = try Self.keys("com.apple.keylayout." + name)
        let sections = (SectionCommand.appleMusic + SectionCommand.library).map(\.key)
        for key in [MenuShortcut.goToCurrentSong, MenuShortcut.playlistFromSelection, MiniPlayerCommand.toggle.key] + sections {
            #expect(keys[String(key.character)]?.needsShift == false, "\(key.character)")
        }
    }

    /// En cada una se puede ampliar sin Mayúsculas, con ⌘+ o con ⌘=.
    @Test(arguments: ["Spanish-ISO", "US", "British", "German", "Italian-Pro", "Spanish"])
    func enlargingNeverNeedsShift(_ name: String) throws {
        let keys = try Self.keys("com.apple.keylayout." + name)
        let enlarging = [TextSizeCommand.increase.key, TextSizeAlternateKey.key].compactMap { keys[String($0.character)] }
        #expect(enlarging.contains { !$0.needsShift })
    }
}
