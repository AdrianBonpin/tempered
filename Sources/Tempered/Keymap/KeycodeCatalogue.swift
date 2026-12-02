import Foundation

/// Every keycode ZMK defines, as **data**: one row per usage, carrying the two
/// spellings a keycap and a sentence each need, the group a Key Selector files it
/// under, and every name ZMK publishes for it.
///
/// The source is ZMK's own `dt-bindings/zmk/keys.h` (with `hid_usage.h`,
/// `hid_usage_pages.h` and `modifiers.h`), which is what
/// [the keycode reference](https://zmk.dev/docs/keymaps/list-of-keycodes) is
/// generated from — transcribed from `zmkfirmware/zmk@08a86e6` (2026-12-02). Every one of its 373 distinct keycodes is a row here, and
/// `KeycodeCatalogueTests` pins all 644 names it publishes against these tables,
/// so a keycode added upstream cannot silently go unnamed.
///
/// It is transcribed data, not a generated artefact: nothing fetches ZMK at build
/// or test time, and the completeness test is the staleness check — a keycode
/// upstream adds shows up as a failing assertion here rather than as a keycap
/// full of hex on someone's keyboard.
///
/// ## The three things a row is for
///
/// | Field | Reader | Example |
/// | --- | --- | --- |
/// | `short` | a keycap, a picker row | `VOL+` |
/// | `plain` | a plain-English sentence (ticket 11) | `Volume Up` |
/// | `group`, `aliases` | the Key Selector (ticket 09) | `.media`, `["C_VOL_UP", "M_VOLU"]` |
///
/// ## Pages, and the one place they overlap
///
/// ZMK writes a keycode as `ZMK_HID_USAGE(page, id) = (page << 16) | id`
/// (`hid_usage_pages.h`), and a modifier-wrapped keycode as
/// `APPLY_MODS(mods, keycode) = (mods << 24) | keycode` (`modifiers.h`). So a
/// value carries its page, and a row here is keyed by the whole value — a
/// page-prefixed `0x70014` and a bare `0x14` are the same row, and a
/// modifier-wrapped `0x0207001E` (`LS(NUMBER_1)`) is a row of its own, because
/// ZMK publishes `EXCLAMATION` as a keycode in its own right.
///
/// The **bare** spelling has no page bits, and ZMK's two pages overlap: 0xE2 is
/// Left Alt on the keyboard page and Mute on the consumer page, 0x70 is F21 and
/// Brightness Down, 0xCD is Keypad Space and Play/Pause, 0xE9 is ZMK's Stop
/// extension and Volume Up. A bare id therefore cannot be resolved by "whichever
/// table has it" — that is the collision `HIDUsageName` used to have, and it
/// becomes real the moment the keyboard page carries its full ZMK set. The bare
/// spelling is the Synthetic Temper's flat numbering (see
/// `HIDUsageName`), and it spends exactly `bareConsumerIDs` on the consumer
/// page; every other bare id is a keyboard-page id.
enum KeycodeCatalogue {
    /// The two spellings a row carries, in the shape `HIDUsageName` hands out.
    typealias Spelling = HIDUsageName.Spelling

    /// The group a Key Selector files a keycode under.
    ///
    /// The spec names seven headings (Letters / Digits / Navigation / Function
    /// keys / Media / Keypad / Modifiers); the four others here are the
    /// keycodes that would otherwise have nowhere to go — punctuation, the
    /// editing keys, the power keys, and the international/language keys.
    /// **Media** is the consumer page's group: HID puts transport, brightness,
    /// application-launch and application-control usages on page 0x0C, and
    /// ZMK's keyboard-page media extensions (0xE8–0xFB) are media keys too.
    enum Group: String, CaseIterable, Sendable {
        case letters
        case digits
        case symbols
        case editing
        case navigation
        case function
        case keypad
        case modifiers
        case media
        case power
        case language

        /// The heading a Key Selector draws for this group.
        var title: String {
            switch self {
            case .letters: "Letters"
            case .digits: "Digits"
            case .symbols: "Symbols"
            case .editing: "Editing"
            case .navigation: "Navigation"
            case .function: "Function keys"
            case .keypad: "Keypad"
            case .modifiers: "Modifiers"
            case .media: "Media"
            case .power: "Power"
            case .language: "Language"
            }
        }
    }

    /// One keycode: the value a binding carries, its two spellings, its group,
    /// and every name ZMK publishes for it.
    struct Entry: Equatable, Sendable {
        /// The whole value, spelled as ZMK spells it: page-prefixed, and
        /// modifier-wrapped when ZMK publishes a wrapped alias
        /// (`EXCLAMATION` is `0x0207001E`).
        let usage: UInt32

        /// The page the usage is on, decoded from `usage` (0x07 keyboard, 0x0C
        /// consumer, 0x01 generic desktop).
        var page: UInt32 { HIDUsage.page(of: usage) }

        /// The id inside that page — for a modifier-wrapped alias, the id of the
        /// key it wraps.
        var id: UInt32 { HIDUsage.id(of: usage) }

        /// The keycap form: `VOL+`, `LGUI`, `Play/Pause`, `!`.
        let short: String

        /// The plain-English form: `Volume Up`, `Left GUI`, `Exclamation Mark`.
        let plain: String

        /// The group a Key Selector files this keycode under.
        let group: Group

        /// Every name ZMK publishes for this keycode, the canonical one first —
        /// `LEFT_GUI`, `LGUI`, `LWIN`, `LEFT_COMMAND`, `LCMD`, … — plus the
        /// words a keymap owner searches by that ZMK does not spell (`cmd`,
        /// `win`, `play`).
        let aliases: [String]

        /// The two spellings, in the shape `HIDUsageName` hands out.
        var spelling: HIDUsageName.Spelling {
            HIDUsageName.Spelling(short: short, plain: plain)
        }

        /// Whether this keycode answers to `query`: its short spelling, its plain
        /// spelling, or any published name. Case-insensitive, and an empty query
        /// matches everything — a Key Selector's empty search is its full list.
        func matches(_ query: String) -> Bool {
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return true }
            if short.lowercased().contains(needle) || plain.lowercased().contains(needle) {
                return true
            }
            return aliases.contains { $0.lowercased().contains(needle) }
        }
    }

    /// Every keycode ZMK publishes, in value order: generic-desktop power, the
    /// keyboard page, the consumer page, and the modifier-wrapped aliases last.
    static let entries: [Entry] = [
        e(0x10081, "PWR", "System Power Down", .power, ["SYSTEM_POWER", "SYS_PWR"]),
        e(0x10082, "SLEEP", "System Sleep", .power, ["SYSTEM_SLEEP", "SYS_SLEEP"]),
        e(0x10083, "WAKE", "System Wake Up", .power, ["SYSTEM_WAKE_UP", "SYS_WAKE"]),
        e(0x70004, "A", "A", .letters, ["A"]),
        e(0x70005, "B", "B", .letters, ["B"]),
        e(0x70006, "C", "C", .letters, ["C"]),
        e(0x70007, "D", "D", .letters, ["D"]),
        e(0x70008, "E", "E", .letters, ["E"]),
        e(0x70009, "F", "F", .letters, ["F"]),
        e(0x7000A, "G", "G", .letters, ["G"]),
        e(0x7000B, "H", "H", .letters, ["H"]),
        e(0x7000C, "I", "I", .letters, ["I"]),
        e(0x7000D, "J", "J", .letters, ["J"]),
        e(0x7000E, "K", "K", .letters, ["K"]),
        e(0x7000F, "L", "L", .letters, ["L"]),
        e(0x70010, "M", "M", .letters, ["M"]),
        e(0x70011, "N", "N", .letters, ["N"]),
        e(0x70012, "O", "O", .letters, ["O"]),
        e(0x70013, "P", "P", .letters, ["P"]),
        e(0x70014, "Q", "Q", .letters, ["Q"]),
        e(0x70015, "R", "R", .letters, ["R"]),
        e(0x70016, "S", "S", .letters, ["S"]),
        e(0x70017, "T", "T", .letters, ["T"]),
        e(0x70018, "U", "U", .letters, ["U"]),
        e(0x70019, "V", "V", .letters, ["V"]),
        e(0x7001A, "W", "W", .letters, ["W"]),
        e(0x7001B, "X", "X", .letters, ["X"]),
        e(0x7001C, "Y", "Y", .letters, ["Y"]),
        e(0x7001D, "Z", "Z", .letters, ["Z"]),
        e(0x7001E, "1", "1", .digits, ["NUMBER_1", "N1", "NUM_1"]),
        e(0x7001F, "2", "2", .digits, ["NUMBER_2", "N2", "NUM_2"]),
        e(0x70020, "3", "3", .digits, ["NUMBER_3", "N3", "NUM_3"]),
        e(0x70021, "4", "4", .digits, ["NUMBER_4", "N4", "NUM_4"]),
        e(0x70022, "5", "5", .digits, ["NUMBER_5", "N5", "NUM_5"]),
        e(0x70023, "6", "6", .digits, ["NUMBER_6", "N6", "NUM_6"]),
        e(0x70024, "7", "7", .digits, ["NUMBER_7", "N7", "NUM_7"]),
        e(0x70025, "8", "8", .digits, ["NUMBER_8", "N8", "NUM_8"]),
        e(0x70026, "9", "9", .digits, ["NUMBER_9", "N9", "NUM_9"]),
        e(0x70027, "0", "0", .digits, ["NUMBER_0", "N0", "NUM_0"]),
        e(0x70028, "ENT", "Enter", .editing, ["RETURN", "ENTER", "RET"]),
        e(0x70029, "ESC", "Escape", .editing, ["ESCAPE", "ESC"]),
        e(0x7002A, "BSPC", "Backspace", .editing, ["BACKSPACE", "BSPC", "BKSP", "delete backwards"]),
        e(0x7002B, "TAB", "Tab", .editing, ["TAB"]),
        e(0x7002C, "SPC", "Space", .editing, ["SPACE", "SPC", "spacebar"]),
        e(0x7002D, "-", "Minus", .symbols, ["MINUS"]),
        e(0x7002E, "=", "Equals", .symbols, ["EQUAL", "EQL"]),
        e(0x7002F, "[", "Left Bracket", .symbols, ["LEFT_BRACKET", "LBKT"]),
        e(0x70030, "]", "Right Bracket", .symbols, ["RIGHT_BRACKET", "RBKT"]),
        e(0x70031, "\\\\", "Backslash", .symbols, ["BACKSLASH", "BSLH"]),
        e(0x70032, "#", "Non-US Hash", .symbols, ["NON_US_HASH", "NUHS"]),
        e(0x70033, ";", "Semicolon", .symbols, ["SEMICOLON", "SEMI", "SCLN"]),
        e(0x70034, "'", "Apostrophe", .symbols, ["SINGLE_QUOTE", "SQT", "APOSTROPHE", "APOS", "QUOT"]),
        e(0x70035, "`", "Grave Accent", .symbols, ["GRAVE", "GRAV"]),
        e(0x70036, ",", "Comma", .symbols, ["COMMA", "CMMA"]),
        e(0x70037, ".", "Period", .symbols, ["PERIOD", "DOT"]),
        e(0x70038, "/", "Slash", .symbols, ["SLASH", "FSLH"]),
        e(0x70039, "CAPS", "Caps Lock", .editing, ["CAPSLOCK", "CAPS", "CLCK"]),
        e(0x7003A, "F1", "F1", .function, ["F1"]),
        e(0x7003B, "F2", "F2", .function, ["F2"]),
        e(0x7003C, "F3", "F3", .function, ["F3"]),
        e(0x7003D, "F4", "F4", .function, ["F4"]),
        e(0x7003E, "F5", "F5", .function, ["F5"]),
        e(0x7003F, "F6", "F6", .function, ["F6"]),
        e(0x70040, "F7", "F7", .function, ["F7"]),
        e(0x70041, "F8", "F8", .function, ["F8"]),
        e(0x70042, "F9", "F9", .function, ["F9"]),
        e(0x70043, "F10", "F10", .function, ["F10"]),
        e(0x70044, "F11", "F11", .function, ["F11"]),
        e(0x70045, "F12", "F12", .function, ["F12"]),
        e(0x70046, "PRTSC", "Print Screen", .editing, ["PRINTSCREEN", "PSCRN", "PRSC"]),
        e(0x70047, "SLCK", "Scroll Lock", .editing, ["SCROLLLOCK", "SLCK", "SCLK"]),
        e(0x70048, "PAUSE", "Pause", .editing, ["PAUSE_BREAK", "PAUS"]),
        e(0x70049, "INS", "Insert", .editing, ["INSERT", "INS"]),
        e(0x7004A, "HOME", "Home", .navigation, ["HOME"]),
        e(0x7004B, "PGUP", "Page Up", .navigation, ["PAGE_UP", "PG_UP", "PGUP"]),
        e(0x7004C, "DEL", "Delete", .editing, ["DELETE", "DEL"]),
        e(0x7004D, "END", "End", .navigation, ["END"]),
        e(0x7004E, "PGDN", "Page Down", .navigation, ["PAGE_DOWN", "PG_DN", "PGDN"]),
        e(0x7004F, "RIGHT", "Right Arrow", .navigation, ["RIGHT_ARROW", "RIGHT", "RARW"]),
        e(0x70050, "LEFT", "Left Arrow", .navigation, ["LEFT_ARROW", "LEFT", "LARW"]),
        e(0x70051, "DOWN", "Down Arrow", .navigation, ["DOWN_ARROW", "DOWN", "DARW"]),
        e(0x70052, "UP", "Up Arrow", .navigation, ["UP_ARROW", "UP", "UARW"]),
        e(0x70053, "KPNUM", "Keypad Num Lock", .keypad, ["KP_NUMLOCK", "KP_NUM", "KP_NLCK"]),
        e(0x70054, "KP/", "Keypad Divide", .keypad, ["KP_DIVIDE", "KP_SLASH", "KDIV"]),
        e(0x70055, "KP*", "Keypad Multiply", .keypad, ["KP_MULTIPLY", "KP_ASTERISK", "KMLT"]),
        e(0x70056, "KP-", "Keypad Minus", .keypad, ["KP_MINUS", "KP_SUBTRACT", "KMIN"]),
        e(0x70057, "KP+", "Keypad Plus", .keypad, ["KP_PLUS", "KPLS"]),
        e(0x70058, "KPENT", "Keypad Enter", .keypad, ["KP_ENTER"]),
        e(0x70059, "KP1", "Keypad 1", .keypad, ["KP_NUMBER_1", "KP_N1"]),
        e(0x7005A, "KP2", "Keypad 2", .keypad, ["KP_NUMBER_2", "KP_N2"]),
        e(0x7005B, "KP3", "Keypad 3", .keypad, ["KP_NUMBER_3", "KP_N3"]),
        e(0x7005C, "KP4", "Keypad 4", .keypad, ["KP_NUMBER_4", "KP_N4"]),
        e(0x7005D, "KP5", "Keypad 5", .keypad, ["KP_NUMBER_5", "KP_N5"]),
        e(0x7005E, "KP6", "Keypad 6", .keypad, ["KP_NUMBER_6", "KP_N6"]),
        e(0x7005F, "KP7", "Keypad 7", .keypad, ["KP_NUMBER_7", "KP_N7"]),
        e(0x70060, "KP8", "Keypad 8", .keypad, ["KP_NUMBER_8", "KP_N8"]),
        e(0x70061, "KP9", "Keypad 9", .keypad, ["KP_NUMBER_9", "KP_N9"]),
        e(0x70062, "KP0", "Keypad 0", .keypad, ["KP_NUMBER_0", "KP_N0"]),
        e(0x70063, "KP.", "Keypad Decimal", .keypad, ["KP_DOT"]),
        e(0x70064, "NUBS", "Non-US Backslash", .symbols, ["NON_US_BACKSLASH", "NON_US_BSLH", "NUBS"]),
        e(0x70065, "APP", "Application", .editing, ["K_APPLICATION", "K_APP", "K_CONTEXT_MENU", "K_CMENU", "GUI"]),
        e(0x70066, "PWR", "Power", .power, ["K_POWER", "K_PWR"]),
        e(0x70067, "KP=", "Keypad Equals", .keypad, ["KP_EQUAL"]),
        e(0x70068, "F13", "F13", .function, ["F13"]),
        e(0x70069, "F14", "F14", .function, ["F14"]),
        e(0x7006A, "F15", "F15", .function, ["F15"]),
        e(0x7006B, "F16", "F16", .function, ["F16"]),
        e(0x7006C, "F17", "F17", .function, ["F17"]),
        e(0x7006D, "F18", "F18", .function, ["F18"]),
        e(0x7006E, "F19", "F19", .function, ["F19"]),
        e(0x7006F, "F20", "F20", .function, ["F20"]),
        e(0x70070, "F21", "F21", .function, ["F21"]),
        e(0x70071, "F22", "F22", .function, ["F22"]),
        e(0x70072, "F23", "F23", .function, ["F23"]),
        e(0x70073, "F24", "F24", .function, ["F24"]),
        e(0x70074, "EXEC", "Execute", .editing, ["K_EXECUTE", "K_EXEC"]),
        e(0x70075, "HELP", "Help", .editing, ["K_HELP"]),
        e(0x70076, "MENU", "Menu", .editing, ["K_MENU"]),
        e(0x70077, "SELECT", "Select", .editing, ["K_SELECT"]),
        e(0x70078, "STOP", "Stop", .editing, ["K_STOP"]),
        e(0x70079, "AGAIN", "Again", .editing, ["K_AGAIN", "K_REDO"]),
        e(0x7007A, "UNDO", "Undo", .editing, ["K_UNDO", "UNDO"]),
        e(0x7007B, "CUT", "Cut", .editing, ["K_CUT", "CUT"]),
        e(0x7007C, "COPY", "Copy", .editing, ["K_COPY", "COPY"]),
        e(0x7007D, "PASTE", "Paste", .editing, ["K_PASTE", "PSTE"]),
        e(0x7007E, "FIND", "Find", .editing, ["K_FIND"]),
        e(0x7007F, "MUTE", "Mute", .media, ["K_MUTE"]),
        e(0x70080, "VOL+", "Volume Up", .media, ["K_VOLUME_UP", "K_VOL_UP", "VOLU"]),
        e(0x70081, "VOL-", "Volume Down", .media, ["K_VOLUME_DOWN", "K_VOL_DN", "VOLD"]),
        e(0x70082, "LCAPS", "Locking Caps Lock", .editing, ["LOCKING_CAPS", "LCAPS"]),
        e(0x70083, "LNUM", "Locking Num Lock", .editing, ["LOCKING_NUM", "LNLCK"]),
        e(0x70084, "LSLCK", "Locking Scroll Lock", .editing, ["LOCKING_SCROLL", "LSLCK"]),
        e(0x70085, "KP,", "Keypad Comma", .keypad, ["KP_COMMA"]),
        e(0x70086, "KP=AS", "Keypad Equals (AS/400)", .keypad, ["KP_EQUAL_AS400"]),
        e(0x70087, "INT1", "International 1", .language, ["INTERNATIONAL_1", "INT1", "INT_RO"]),
        e(0x70088, "INT2", "International 2", .language, ["INTERNATIONAL_2", "INT2", "INT_KATAKANAHIRAGANA", "INT_KANA"]),
        e(0x70089, "INT3", "International 3", .language, ["INTERNATIONAL_3", "INT3", "INT_YEN"]),
        e(0x7008A, "INT4", "International 4", .language, ["INTERNATIONAL_4", "INT4", "INT_HENKAN"]),
        e(0x7008B, "INT5", "International 5", .language, ["INTERNATIONAL_5", "INT5", "INT_MUHENKAN"]),
        e(0x7008C, "INT6", "International 6", .language, ["INTERNATIONAL_6", "INT6", "INT_KPJPCOMMA"]),
        e(0x7008D, "INT7", "International 7", .language, ["INTERNATIONAL_7", "INT7"]),
        e(0x7008E, "INT8", "International 8", .language, ["INTERNATIONAL_8", "INT8"]),
        e(0x7008F, "INT9", "International 9", .language, ["INTERNATIONAL_9", "INT9"]),
        e(0x70090, "LANG1", "Language 1", .language, ["LANGUAGE_1", "LANG1", "LANG_HANGEUL"]),
        e(0x70091, "LANG2", "Language 2", .language, ["LANGUAGE_2", "LANG2", "LANG_HANJA"]),
        e(0x70092, "LANG3", "Language 3", .language, ["LANGUAGE_3", "LANG3", "LANG_KATAKANA"]),
        e(0x70093, "LANG4", "Language 4", .language, ["LANGUAGE_4", "LANG4", "LANG_HIRAGANA"]),
        e(0x70094, "LANG5", "Language 5", .language, ["LANGUAGE_5", "LANG5", "LANG_ZENKAKUHANKAKU"]),
        e(0x70095, "LANG6", "Language 6", .language, ["LANGUAGE_6", "LANG6"]),
        e(0x70096, "LANG7", "Language 7", .language, ["LANGUAGE_7", "LANG7"]),
        e(0x70097, "LANG8", "Language 8", .language, ["LANGUAGE_8", "LANG8"]),
        e(0x70098, "LANG9", "Language 9", .language, ["LANGUAGE_9", "LANG9"]),
        e(0x70099, "AERASE", "Alternate Erase", .editing, ["ALT_ERASE"]),
        e(0x7009A, "SYSREQ", "System Request", .editing, ["SYSREQ", "ATTENTION"]),
        e(0x7009B, "CANCEL", "Cancel", .editing, ["K_CANCEL"]),
        e(0x7009C, "CLEAR", "Clear", .editing, ["CLEAR"]),
        e(0x7009D, "PRIOR", "Prior", .editing, ["PRIOR"]),
        e(0x7009E, "RET2", "Return", .editing, ["RETURN2", "RET2"]),
        e(0x7009F, "SEP", "Separator", .editing, ["SEPARATOR"]),
        e(0x700A0, "OUT", "Out", .editing, ["OUT"]),
        e(0x700A1, "OPER", "Oper", .editing, ["OPER"]),
        e(0x700A2, "CLRAGN", "Clear/Again", .editing, ["CLEAR_AGAIN"]),
        e(0x700A3, "CRSEL", "CrSel", .editing, ["CRSEL"]),
        e(0x700A4, "EXSEL", "ExSel", .editing, ["EXSEL"]),
        e(0x700B4, "CURU", "Currency Unit", .editing, ["CURU"]),
        e(0x700B6, "KP(", "Keypad Left Parenthesis", .keypad, ["KP_LEFT_PARENTHESIS", "KP_LPAR"]),
        e(0x700B7, "KP)", "Keypad Right Parenthesis", .keypad, ["KP_RIGHT_PARENTHESIS", "KP_RPAR"]),
        e(0x700CD, "KPSPC", "Keypad Space", .keypad, ["KSPC"]),
        e(0x700D8, "KPCLR", "Keypad Clear", .keypad, ["KP_CLEAR"]),
        e(0x700E0, "LCTRL", "Left Control", .modifiers, ["LEFT_CONTROL", "LCTRL", "LCTL", "ctrl", "control"]),
        e(0x700E1, "LSHFT", "Left Shift", .modifiers, ["LEFT_SHIFT", "LSHIFT", "LSHFT", "LSFT", "shift"]),
        e(0x700E2, "LALT", "Left Alt", .modifiers, ["LEFT_ALT", "LALT", "alt", "option", "opt"]),
        e(0x700E3, "LGUI", "Left GUI", .modifiers, ["LEFT_GUI", "LGUI", "LEFT_WIN", "LWIN", "LEFT_COMMAND", "LCMD", "LEFT_META", "LMETA", "cmd", "command", "win", "windows", "meta", "super", "gui"]),
        e(0x700E4, "RCTRL", "Right Control", .modifiers, ["RIGHT_CONTROL", "RCTRL", "RCTL", "ctrl", "control"]),
        e(0x700E5, "RSHFT", "Right Shift", .modifiers, ["RIGHT_SHIFT", "RSHIFT", "RSHFT", "RSFT", "shift"]),
        e(0x700E6, "RALT", "Right Alt", .modifiers, ["RIGHT_ALT", "RALT", "alt", "option", "opt"]),
        e(0x700E7, "RGUI", "Right GUI", .modifiers, ["RIGHT_GUI", "RGUI", "RIGHT_WIN", "RWIN", "RIGHT_COMMAND", "RCMD", "RIGHT_META", "RMETA", "cmd", "command", "win", "windows", "meta", "super", "gui"]),
        e(0x700E8, "Play/Pause", "Play/Pause", .media, ["K_PLAY_PAUSE", "K_PP", "play", "pause", "media", "transport"]),
        e(0x700E9, "STOP", "Stop", .media, ["K_STOP2"]),
        e(0x700EA, "PREV", "Previous Track", .media, ["K_PREVIOUS", "K_PREV"]),
        e(0x700EB, "NEXT", "Next Track", .media, ["K_NEXT"]),
        e(0x700EC, "EJECT", "Eject", .media, ["K_EJECT"]),
        e(0x700ED, "VOL+", "Volume Up", .media, ["K_VOLUME_UP2", "K_VOL_UP2"]),
        e(0x700EE, "VOL-", "Volume Down", .media, ["K_VOLUME_DOWN2", "K_VOL_DN2"]),
        e(0x700EF, "MUTE", "Mute", .media, ["K_MUTE2"]),
        e(0x700F0, "WWW", "Web Browser", .media, ["K_WWW"]),
        e(0x700F1, "BACK", "Back", .media, ["K_BACK"]),
        e(0x700F2, "FWD", "Forward", .media, ["K_FORWARD"]),
        e(0x700F3, "STOP", "Stop", .media, ["K_STOP3"]),
        e(0x700F4, "FIND", "Find", .media, ["K_FIND2"]),
        e(0x700F5, "SCR+", "Scroll Up", .media, ["K_SCROLL_UP"]),
        e(0x700F6, "SCR-", "Scroll Down", .media, ["K_SCROLL_DOWN"]),
        e(0x700F7, "EDIT", "Edit", .media, ["K_EDIT"]),
        e(0x700F8, "SLEEP", "Sleep", .power, ["K_SLEEP"]),
        e(0x700F9, "LOCK", "Lock Screen", .power, ["K_LOCK", "K_SCREENSAVER", "K_COFFEE"]),
        e(0x700FA, "REFR", "Refresh", .media, ["K_REFRESH"]),
        e(0x700FB, "CALC", "Calculator", .media, ["K_CALCULATOR", "K_CALC"]),
        e(0xC0030, "PWR", "Power", .power, ["C_POWER", "C_PWR"]),
        e(0xC0031, "RESET", "Reset", .power, ["C_RESET"]),
        e(0xC0032, "SLEEP", "Sleep", .power, ["C_SLEEP"]),
        e(0xC0034, "SLEEP", "Sleep Mode", .power, ["C_SLEEP_MODE"]),
        e(0xC0040, "MENU", "Menu", .media, ["C_MENU"]),
        e(0xC0041, "MENU PICK", "Menu Pick", .media, ["C_MENU_PICK", "C_MENU_SELECT"]),
        e(0xC0042, "MENU UP", "Menu Up", .media, ["C_MENU_UP"]),
        e(0xC0043, "MENU DN", "Menu Down", .media, ["C_MENU_DOWN"]),
        e(0xC0044, "MENU L", "Menu Left", .media, ["C_MENU_LEFT"]),
        e(0xC0045, "MENU R", "Menu Right", .media, ["C_MENU_RIGHT"]),
        e(0xC0046, "MENU ESC", "Menu Escape", .media, ["C_MENU_ESCAPE", "C_MENU_ESC"]),
        e(0xC0047, "MENU +", "Menu Increase", .media, ["C_MENU_INCREASE", "C_MENU_INC"]),
        e(0xC0048, "MENU -", "Menu Decrease", .media, ["C_MENU_DECREASE", "C_MENU_DEC"]),
        e(0xC0060, "DOS", "Data On Screen", .media, ["C_DATA_ON_SCREEN"]),
        e(0xC0061, "CC", "Captions", .media, ["C_CAPTIONS", "C_SUBTITLES"]),
        e(0xC0065, "SNAP", "Snapshot", .media, ["C_SNAPSHOT"]),
        e(0xC0067, "PIP", "Picture In Picture", .media, ["C_PIP"]),
        e(0xC0069, "RED", "Red Button", .media, ["C_RED_BUTTON", "C_RED"]),
        e(0xC006A, "GREEN", "Green Button", .media, ["C_GREEN_BUTTON", "C_GREEN"]),
        e(0xC006B, "BLUE", "Blue Button", .media, ["C_BLUE_BUTTON", "C_BLUE"]),
        e(0xC006C, "YELLOW", "Yellow Button", .media, ["C_YELLOW_BUTTON", "C_YELLOW"]),
        e(0xC006D, "ASPECT", "Aspect Ratio", .media, ["C_ASPECT"]),
        e(0xC006F, "BRI+", "Brightness Up", .media, ["C_BRIGHTNESS_INC", "C_BRI_INC", "C_BRI_UP", "brightness", "screen", "brighter"]),
        e(0xC0070, "BRI-", "Brightness Down", .media, ["C_BRIGHTNESS_DEC", "C_BRI_DEC", "C_BRI_DN", "brightness", "screen", "dimmer"]),
        e(0xC0072, "BKLT", "Backlight Toggle", .media, ["C_BACKLIGHT_TOGGLE", "C_BKLT_TOG"]),
        e(0xC0073, "BRI MIN", "Brightness Minimum", .media, ["C_BRIGHTNESS_MINIMUM", "C_BRI_MIN"]),
        e(0xC0074, "BRI MAX", "Brightness Maximum", .media, ["C_BRIGHTNESS_MAXIMUM", "C_BRI_MAX"]),
        e(0xC0075, "BRI AUTO", "Brightness Auto", .media, ["C_BRIGHTNESS_AUTO", "C_BRI_AUTO"]),
        e(0xC0082, "STEP", "Media Step", .media, ["C_MEDIA_STEP", "C_MODE_STEP"]),
        e(0xC0083, "RECALL", "Recall Last", .media, ["C_RECALL_LAST", "C_CHAN_LAST"]),
        e(0xC0088, "PC", "Media Computer", .media, ["C_MEDIA_COMPUTER"]),
        e(0xC0089, "TV", "Media TV", .media, ["C_MEDIA_TV"]),
        e(0xC008A, "WWW", "Media WWW", .media, ["C_MEDIA_WWW"]),
        e(0xC008B, "DVD", "Media DVD", .media, ["C_MEDIA_DVD"]),
        e(0xC008C, "PHONE", "Media Phone", .media, ["C_MEDIA_PHONE"]),
        e(0xC008D, "GUIDE", "Media Guide", .media, ["C_MEDIA_GUIDE"]),
        e(0xC008E, "VIDPHN", "Media Videophone", .media, ["C_MEDIA_VIDEOPHONE"]),
        e(0xC008F, "GAMES", "Media Games", .media, ["C_MEDIA_GAMES"]),
        e(0xC0090, "MSGS", "Media Messages", .media, ["C_MEDIA_MESSAGES"]),
        e(0xC0091, "CD", "Media CD", .media, ["C_MEDIA_CD"]),
        e(0xC0092, "VCR", "Media VCR", .media, ["C_MEDIA_VCR"]),
        e(0xC0093, "TUNER", "Media Tuner", .media, ["C_MEDIA_TUNER"]),
        e(0xC0094, "QUIT", "Quit", .media, ["C_QUIT"]),
        e(0xC0095, "HELP", "Help", .media, ["C_HELP"]),
        e(0xC0096, "TAPE", "Media Tape", .media, ["C_MEDIA_TAPE"]),
        e(0xC0097, "CABLE", "Media Cable", .media, ["C_MEDIA_CABLE"]),
        e(0xC0098, "SAT", "Media Satellite", .media, ["C_MEDIA_SATELLITE"]),
        e(0xC009A, "HOME", "Media Home", .media, ["C_MEDIA_HOME"]),
        e(0xC009C, "CH+", "Channel Up", .media, ["C_CHANNEL_INC", "C_CHAN_INC"]),
        e(0xC009D, "CH-", "Channel Down", .media, ["C_CHANNEL_DEC", "C_CHAN_DEC"]),
        e(0xC00A0, "VCR+", "Media VCR Plus", .media, ["C_MEDIA_VCR_PLUS"]),
        e(0xC00B0, "PLAY", "Play", .media, ["C_PLAY", "play", "media", "transport"]),
        e(0xC00B1, "PAUSE", "Pause", .media, ["C_PAUSE", "pause", "media", "transport"]),
        e(0xC00B2, "REC", "Record", .media, ["C_RECORD", "C_REC"]),
        e(0xC00B3, "FF", "Fast Forward", .media, ["C_FAST_FORWARD", "C_FF"]),
        e(0xC00B4, "REW", "Rewind", .media, ["C_REWIND", "C_RW"]),
        e(0xC00B5, "NEXT", "Next Track", .media, ["C_NEXT", "M_NEXT", "next", "track", "media", "skip"]),
        e(0xC00B6, "PREV", "Previous Track", .media, ["C_PREVIOUS", "C_PREV", "M_PREV", "previous", "prev", "track", "media"]),
        e(0xC00B7, "STOP", "Stop", .media, ["C_STOP", "M_STOP", "stop", "media"]),
        e(0xC00B8, "EJECT", "Eject", .media, ["C_EJECT", "M_EJCT", "eject", "media"]),
        e(0xC00B9, "SHUF", "Shuffle", .media, ["C_RANDOM_PLAY", "C_SHUFFLE"]),
        e(0xC00BC, "REPEAT", "Repeat", .media, ["C_REPEAT"]),
        e(0xC00BF, "SLOW", "Slow Tracking", .media, ["C_SLOW_TRACKING", "C_SLOW2"]),
        e(0xC00CC, "STP/EJ", "Stop/Eject", .media, ["C_STOP_EJECT"]),
        e(0xC00CD, "PLAY", "Play/Pause", .media, ["C_PLAY_PAUSE", "C_PP", "M_PLAY", "play", "pause", "media", "transport"]),
        e(0xC00CF, "DICTATE", "Voice Command", .media, ["C_VOICE_COMMAND"]),
        e(0xC00E2, "MUTE", "Mute", .media, ["C_MUTE", "M_MUTE", "mute", "silence"]),
        e(0xC00E5, "BASS", "Bass Boost", .media, ["C_BASS_BOOST"]),
        e(0xC00E9, "VOL+", "Volume Up", .media, ["C_VOLUME_UP", "C_VOL_UP", "M_VOLU", "volume", "louder"]),
        e(0xC00EA, "VOL-", "Volume Down", .media, ["C_VOLUME_DOWN", "C_VOL_DN", "M_VOLD", "volume", "quieter"]),
        e(0xC00F5, "SLOW", "Slow", .media, ["C_SLOW"]),
        e(0xC0173, "ALT AUD", "Alternate Audio", .media, ["C_ALTERNATE_AUDIO_INCREMENT", "C_ALT_AUDIO_INC"]),
        e(0xC0183, "CCC", "Consumer Control Configuration", .media, ["C_AL_CCC"]),
        e(0xC0184, "WORD", "Word Processor", .media, ["C_AL_WORD"]),
        e(0xC0185, "EDITOR", "Text Editor", .media, ["C_AL_TEXT_EDITOR"]),
        e(0xC0186, "SHEET", "Spreadsheet", .media, ["C_AL_SPREADSHEET", "C_AL_SHEET"]),
        e(0xC0187, "GRAPHICS", "Graphics Editor", .media, ["C_AL_GRAPHICS_EDITOR"]),
        e(0xC0188, "SLIDES", "Presentation", .media, ["C_AL_PRESENTATION"]),
        e(0xC0189, "DB", "Database", .media, ["C_AL_DATABASE", "C_AL_DB"]),
        e(0xC018A, "EMAIL", "Email", .media, ["C_AL_EMAIL", "C_AL_MAIL"]),
        e(0xC018B, "NEWS", "News", .media, ["C_AL_NEWS"]),
        e(0xC018C, "VOICEMAIL", "Voicemail", .media, ["C_AL_VOICEMAIL"]),
        e(0xC018D, "CONTACTS", "Contacts", .media, ["C_AL_CONTACTS", "C_AL_ADDRESS_BOOK"]),
        e(0xC018E, "CALENDAR", "Calendar", .media, ["C_AL_CALENDAR", "C_AL_CAL"]),
        e(0xC018F, "TASKS", "Task Manager", .media, ["C_AL_TASK_MANAGER"]),
        e(0xC0190, "JOURNAL", "Journal", .media, ["C_AL_JOURNAL"]),
        e(0xC0191, "FINANCE", "Finance", .media, ["C_AL_FINANCE"]),
        e(0xC0192, "CALC", "Calculator", .media, ["C_AL_CALCULATOR", "C_AL_CALC"]),
        e(0xC0193, "AV CAPTURE", "AV Capture", .media, ["C_AL_AV_CAPTURE_PLAYBACK"]),
        e(0xC0194, "COMPUTER", "My Computer", .media, ["C_AL_MY_COMPUTER"]),
        e(0xC0196, "WWW", "Web Browser", .media, ["C_AL_WWW"]),
        e(0xC0199, "CHAT", "Network Chat", .media, ["C_AL_NETWORK_CHAT", "C_AL_CHAT"]),
        e(0xC019C, "LOGOFF", "Log Off", .power, ["C_AL_LOGOFF"]),
        e(0xC019E, "LOCK", "Lock Screen", .power, ["C_AL_LOCK", "C_AL_SCREENSAVER", "C_AL_COFFEE"]),
        e(0xC019F, "CONTROL", "Control Panel", .media, ["C_AL_CONTROL_PANEL"]),
        e(0xC01A2, "TASK", "Select Task", .media, ["C_AL_SELECT_TASK"]),
        e(0xC01A3, "NEXT TASK", "Next Task", .media, ["C_AL_NEXT_TASK"]),
        e(0xC01A4, "PREV TASK", "Previous Task", .media, ["C_AL_PREVIOUS_TASK", "C_AL_PREV_TASK"]),
        e(0xC01A6, "HELP", "Help", .media, ["C_AL_HELP"]),
        e(0xC01A7, "DOCUMENTS", "Documents", .media, ["C_AL_DOCUMENTS", "C_AL_DOCS"]),
        e(0xC01AB, "SPELL", "Spell Check", .media, ["C_AL_SPELLCHECK", "C_AL_SPELL"]),
        e(0xC01AE, "LAYOUT", "Keyboard Layout", .media, ["C_AL_KEYBOARD_LAYOUT"]),
        e(0xC01B1, "SAVER", "Screen Saver", .media, ["C_AL_SCREEN_SAVER"]),
        e(0xC01B4, "FILES", "File Browser", .media, ["C_AL_FILE_BROWSER", "C_AL_FILES"]),
        e(0xC01B6, "IMAGES", "Image Browser", .media, ["C_AL_IMAGE_BROWSER", "C_AL_IMAGES"]),
        e(0xC01B7, "AUDIO", "Audio Browser", .media, ["C_AL_AUDIO_BROWSER", "C_AL_AUDIO", "C_AL_MUSIC"]),
        e(0xC01B8, "MOVIES", "Movie Browser", .media, ["C_AL_MOVIE_BROWSER", "C_AL_MOVIES"]),
        e(0xC01BC, "IM", "Instant Messaging", .media, ["C_AL_INSTANT_MESSAGING", "C_AL_IM"]),
        e(0xC01BD, "OEM", "OEM Features", .media, ["C_AL_OEM_FEATURES", "C_AL_TIPS", "C_AL_TUTORIAL"]),
        e(0xC0201, "NEW", "New", .media, ["C_AC_NEW"]),
        e(0xC0202, "OPEN", "Open", .media, ["C_AC_OPEN"]),
        e(0xC0203, "CLOSE", "Close", .media, ["C_AC_CLOSE"]),
        e(0xC0204, "EXIT", "Exit", .media, ["C_AC_EXIT"]),
        e(0xC0207, "SAVE", "Save", .media, ["C_AC_SAVE"]),
        e(0xC0208, "PRINT", "Print", .media, ["C_AC_PRINT"]),
        e(0xC0209, "PROPS", "Properties", .media, ["C_AC_PROPERTIES", "C_AC_PROPS"]),
        e(0xC021A, "UNDO", "Undo", .media, ["C_AC_UNDO"]),
        e(0xC021B, "COPY", "Copy", .media, ["C_AC_COPY"]),
        e(0xC021C, "CUT", "Cut", .media, ["C_AC_CUT"]),
        e(0xC021D, "PASTE", "Paste", .media, ["C_AC_PASTE"]),
        e(0xC021F, "FIND", "Find", .media, ["C_AC_FIND"]),
        e(0xC0221, "SEARCH", "Search", .media, ["C_AC_SEARCH"]),
        e(0xC0222, "GOTO", "Go To", .media, ["C_AC_GOTO"]),
        e(0xC0223, "HOME", "Home", .media, ["C_AC_HOME"]),
        e(0xC0224, "BACK", "Back", .media, ["C_AC_BACK"]),
        e(0xC0225, "FWD", "Forward", .media, ["C_AC_FORWARD"]),
        e(0xC0226, "STOP", "Stop", .media, ["C_AC_STOP"]),
        e(0xC0227, "REFR", "Refresh", .media, ["C_AC_REFRESH"]),
        e(0xC022A, "MARKS", "Bookmarks", .media, ["C_AC_BOOKMARKS", "C_AC_FAVORITES", "C_AC_FAVOURITES"]),
        e(0xC022D, "ZOOM+", "Zoom In", .media, ["C_AC_ZOOM_IN"]),
        e(0xC022E, "ZOOM-", "Zoom Out", .media, ["C_AC_ZOOM_OUT"]),
        e(0xC022F, "ZOOM", "Zoom", .media, ["C_AC_ZOOM"]),
        e(0xC0232, "VIEW", "View Toggle", .media, ["C_AC_VIEW_TOGGLE"]),
        e(0xC0233, "SCR+", "Scroll Up", .media, ["C_AC_SCROLL_UP"]),
        e(0xC0234, "SCR-", "Scroll Down", .media, ["C_AC_SCROLL_DOWN"]),
        e(0xC023D, "EDIT", "Edit", .media, ["C_AC_EDIT"]),
        e(0xC025F, "CANCEL", "Cancel", .media, ["C_AC_CANCEL"]),
        e(0xC0269, "INSERT", "Insert", .media, ["C_AC_INSERT", "C_AC_INS"]),
        e(0xC026A, "DELETE", "Delete", .media, ["C_AC_DEL"]),
        e(0xC0279, "REDO", "Redo", .media, ["C_AC_REDO"]),
        e(0xC0289, "REPLY", "Reply", .media, ["C_AC_REPLY"]),
        e(0xC028B, "FWD MAIL", "Forward Mail", .media, ["C_AC_FORWARD_MAIL"]),
        e(0xC028C, "SEND", "Send", .media, ["C_AC_SEND"]),
        e(0xC029D, "LAYOUT", "Next Keyboard Layout", .media, ["C_AC_NEXT_KEYBOARD_LAYOUT_SELECT", "GLOBE"]),
        e(0xC029F, "SHOW WIN", "Show All Windows", .media, ["C_AC_DESKTOP_SHOW_ALL_WINDOWS"]),
        e(0xC02A2, "SHOW APP", "Show All Applications", .media, ["C_AC_DESKTOP_SHOW_ALL_APPLICATIONS"]),
        e(0xC02C7, "IA PREV", "Input Assist Previous", .media, ["C_KEYBOARD_INPUT_ASSIST_PREVIOUS", "C_KBIA_PREV"]),
        e(0xC02C8, "IA NEXT", "Input Assist Next", .media, ["C_KEYBOARD_INPUT_ASSIST_NEXT", "C_KBIA_NEXT"]),
        e(0xC02C9, "IA PREV G", "Input Assist Previous Group", .media, ["C_KEYBOARD_INPUT_ASSIST_PREVIOUS_GROUP", "C_KBIA_PREV_GRP"]),
        e(0xC02CA, "IA NEXT G", "Input Assist Next Group", .media, ["C_KEYBOARD_INPUT_ASSIST_NEXT_GROUP", "C_KBIA_NEXT_GRP"]),
        e(0xC02CB, "IA ACCEPT", "Input Assist Accept", .media, ["C_KEYBOARD_INPUT_ASSIST_ACCEPT", "C_KBIA_ACCEPT"]),
        e(0xC02CC, "IA CANCEL", "Input Assist Cancel", .media, ["C_KEYBOARD_INPUT_ASSIST_CANCEL", "C_KBIA_CANCEL"]),
        e(0x207001E, "!", "Exclamation Mark", .symbols, ["EXCLAMATION", "EXCL", "BANG"]),
        e(0x207001F, "@", "At Sign", .symbols, ["AT_SIGN", "AT", "ATSN"]),
        e(0x2070020, "#", "Number Sign", .symbols, ["HASH", "POUND"]),
        e(0x2070021, "$", "Dollar Sign", .symbols, ["DOLLAR", "DLLR"]),
        e(0x2070022, "%", "Percent Sign", .symbols, ["PERCENT", "PRCNT", "PRCT"]),
        e(0x2070023, "^", "Caret", .symbols, ["CARET", "CRRT"]),
        e(0x2070024, "&", "Ampersand", .symbols, ["AMPERSAND", "AMPS"]),
        e(0x2070025, "*", "Asterisk", .symbols, ["ASTERISK", "ASTRK", "STAR"]),
        e(0x2070026, "(", "Left Parenthesis", .symbols, ["LEFT_PARENTHESIS", "LPAR", "LPRN"]),
        e(0x2070027, ")", "Right Parenthesis", .symbols, ["RIGHT_PARENTHESIS", "RPAR", "RPRN"]),
        e(0x207002D, "_", "Underscore", .symbols, ["UNDERSCORE", "UNDER"]),
        e(0x207002E, "+", "Plus Sign", .symbols, ["PLUS"]),
        e(0x207002F, "{", "Left Brace", .symbols, ["LEFT_BRACE", "LBRC", "LCUR"]),
        e(0x2070030, "}", "Right Brace", .symbols, ["RIGHT_BRACE", "RBRC", "RCUR"]),
        e(0x2070031, "|", "Pipe", .symbols, ["PIPE"]),
        e(0x2070032, "~", "Tilde", .symbols, ["TILDE2"]),
        e(0x2070033, ":", "Colon", .symbols, ["COLON", "COLN"]),
        e(0x2070034, "\"", "Double Quote", .symbols, ["DOUBLE_QUOTES", "DQT"]),
        e(0x2070035, "~", "Tilde", .symbols, ["TILDE", "TILD"]),
        e(0x2070036, "<", "Less Than", .symbols, ["LESS_THAN", "LT", "LABT"]),
        e(0x2070037, ">", "Greater Than", .symbols, ["GREATER_THAN", "GT", "RABT"]),
        e(0x2070038, "?", "Question Mark", .symbols, ["QUESTION", "QMARK"]),
        e(0x2070053, "CLR", "Clear", .symbols, ["CLEAR2"]),
        e(0x2070064, "|", "Pipe", .symbols, ["PIPE2"]),

    ]

    /// The keyboard page's rows, by id — what a keycap looks up for a
    /// keyboard-page usage.
    static let keyboardSpellings: [UInt32: HIDUsageName.Spelling] = spellings(on: HIDUsage.keyboardPage)

    /// The consumer page's rows, by id.
    static let consumerSpellings: [UInt32: HIDUsageName.Spelling] = spellings(on: HIDUsage.consumerPage)

    /// The shifted alias for a **base** id: `0x1E` is `1`, and shift+`1` is `!`.
    ///
    /// ZMK publishes 24 of these — `EXCLAMATION` is `LS(NUMBER_1)`,
    /// `LEFT_BRACE` is `LS(LEFT_BRACKET)` — so a keycode that arrives wrapped in
    /// `MOD_LSFT` reads as the character it types rather than as
    /// `LS(1)`. Keyed by the base id because every alias ZMK publishes is on the
    /// keyboard page.
    static let shifted: [UInt32: HIDUsageName.Spelling] = [
        0x1E: Spelling(short: "!", plain: "Exclamation Mark"),
        0x1F: Spelling(short: "@", plain: "At Sign"),
        0x20: Spelling(short: "#", plain: "Number Sign"),
        0x21: Spelling(short: "$", plain: "Dollar Sign"),
        0x22: Spelling(short: "%", plain: "Percent Sign"),
        0x23: Spelling(short: "^", plain: "Caret"),
        0x24: Spelling(short: "&", plain: "Ampersand"),
        0x25: Spelling(short: "*", plain: "Asterisk"),
        0x26: Spelling(short: "(", plain: "Left Parenthesis"),
        0x27: Spelling(short: ")", plain: "Right Parenthesis"),
        0x2D: Spelling(short: "_", plain: "Underscore"),
        0x2E: Spelling(short: "+", plain: "Plus Sign"),
        0x2F: Spelling(short: "{", plain: "Left Brace"),
        0x30: Spelling(short: "}", plain: "Right Brace"),
        0x31: Spelling(short: "|", plain: "Pipe"),
        0x32: Spelling(short: "~", plain: "Tilde"),
        0x33: Spelling(short: ":", plain: "Colon"),
        0x34: Spelling(short: "\"", plain: "Double Quote"),
        0x35: Spelling(short: "~", plain: "Tilde"),
        0x36: Spelling(short: "<", plain: "Less Than"),
        0x37: Spelling(short: ">", plain: "Greater Than"),
        0x38: Spelling(short: "?", plain: "Question Mark"),
        0x53: Spelling(short: "CLR", plain: "Clear"),
        0x64: Spelling(short: "|", plain: "Pipe"),
    ]

    /// The ids the bare spelling spends on the **consumer** page.
    ///
    /// A bare value carries no page, and the pages overlap, so the flat numbering
    /// has to be told which ids are consumer ones. These are the media and
    /// brightness keys a bare-speaking device writes bare — the Synthetic
    /// Temper's `Keycode.brightnessUp` (0x6F) and its siblings — and they are
    /// exactly the ids ZMK's keyboard page also names (F20, F21, Keypad Space,
    /// Stop, Previous), which is the collision this set resolves.
    ///
    /// `0xE2` is deliberately **not** here: Left Alt is the bare 0xE2, and a
    /// bare-speaking device that wants Mute spells it `0x0C00E2`. A flat
    /// numbering has room for one meaning per number.
    static let bareConsumerIDs: Set<UInt32> = [0x6F, 0x70, 0xB5, 0xB6, 0xB7, 0xCD, 0xE9, 0xEA]

    /// The row for `usage`, in whichever spelling the device sent it.
    ///
    /// - A **modifier-wrapped** value is looked up whole, so `LS(NUMBER_1)` finds
    ///   ZMK's `EXCLAMATION` row.
    /// - A **page-prefixed** value is looked up on its page.
    /// - A **bare** value is the flat numbering: a consumer id when it is one of
    ///   `bareConsumerIDs`, and a keyboard id otherwise.
    /// - A page this client has no names for yields nothing rather than a masked
    ///   guess: naming `0x10009` from the keyboard page's tables would name a key
    ///   the device never sent.
    static func entry(for usage: UInt32) -> Entry? {
        if HIDUsage.modifiers(of: usage) != 0 {
            return byUsage[usage]
        }
        switch HIDUsage.page(of: usage) {
        case 0:
            return bareEntry(id: HIDUsage.id(of: usage))
        case HIDUsage.keyboardPage, HIDUsage.consumerPage, HIDUsage.genericDesktopPage:
            return byUsage[usage]
        default:
            return nil
        }
    }

    /// The bare spelling's row: the flat numbering's consumer ids first, then its
    /// keyboard ids, then the consumer page's ids for a bare id the keyboard page
    /// leaves unassigned (`0xB0` is Play, and the keyboard page names nothing at
    /// 0xB0) — a fallback that cannot collide, because it only runs where the
    /// keyboard page has no name to collide with.
    private static func bareEntry(id: UInt32) -> Entry? {
        byUsage[HIDUsage.usage(page: pageOfBareID(id), id: id)]
    }

    /// Which page a **bare** id is on — the flat numbering's one rule, in the one
    /// place it is written.
    ///
    /// A bare value carries no page of its own, and the tables overlap, so the id
    /// has to be *given* a page before it can be named **or matched against an
    /// observed usage**. That second reader is why this is not private to
    /// `bareEntry`: the Keyboard Test (ticket 16) has to answer "is the usage macOS
    /// just reported the one this bare binding produces?" with the same rule a
    /// keycap names it by, or a `&kp 0xE9` key would glow when Volume Up is pressed
    /// on a real keyboard's consumer interface.
    static func pageOfBareID(_ id: UInt32) -> UInt32 {
        if bareConsumerIDs.contains(id) {
            return HIDUsage.consumerPage
        }
        if byUsage[HIDUsage.usage(page: HIDUsage.keyboardPage, id: id)] != nil {
            return HIDUsage.keyboardPage
        }
        return HIDUsage.consumerPage
    }

    /// Every row in one group, in value order — one Key Selector heading's list.
    static func entries(in group: Group) -> [Entry] {
        entries.filter { $0.group == group }
    }

    /// The rows whose short spelling, plain spelling or published name contains
    /// `query`, in value order. An empty query is every row.
    static func search(_ query: String) -> [Entry] {
        entries.filter { $0.matches(query) }
    }

    /// Every spelling on one page, by id. Modifier-wrapped aliases are not page
    /// rows — they are `shifted` — so they are skipped here.
    private static func spellings(on page: UInt32) -> [UInt32: HIDUsageName.Spelling] {
        var table: [UInt32: HIDUsageName.Spelling] = [:]
        for entry in entries where entry.page == page && HIDUsage.modifiers(of: entry.usage) == 0 {
            table[entry.id] = entry.spelling
        }
        return table
    }

    /// The rows by whole value, for a lookup that must not mask a page or a
    /// modifier away.
    private static let byUsage: [UInt32: Entry] = Dictionary(
        entries.map { ($0.usage, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    /// One row, written the way the table above reads: the value, then what it
    /// is called, where it belongs, and every name it answers to.
    private static func e(
        _ usage: UInt32,
        _ short: String,
        _ plain: String,
        _ group: Group,
        _ aliases: [String]
    ) -> Entry {
        Entry(usage: usage, short: short, plain: plain, group: group, aliases: aliases)
    }
}
