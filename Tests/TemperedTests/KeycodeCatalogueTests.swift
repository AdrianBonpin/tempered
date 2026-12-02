import XCTest
@testable import Tempered

/// The keycode catalogue, pinned against ZMK's own published list.
///
/// The table in `KeycodeCatalogue` is transcribed from ZMK's
/// `dt-bindings/zmk/keys.h` (plus `hid_usage.h`, `hid_usage_pages.h` and
/// `modifiers.h`), which is what
/// [zmk.dev's keycode reference](https://zmk.dev/docs/keymaps/list-of-keycodes)
/// is generated from. `published` below is that list, frozen: every one of the
/// 644 names ZMK publishes, with the value it expands to. A keycode added
/// upstream, or a name dropped from the tables here, fails
/// `testEveryKeycodeZMKPublishesIsNamed`.
///
/// The rest of the file pins what the tables are *for*: the keycap that used to
/// read `0x700E8` now reads `Play/Pause`; ZMK's modifier wrapping decodes
/// (`LS(NUMBER_1)` is `!`); a bare consumer id is never read as a keyboard key;
/// and an unknown usage says so instead of shouting hex.
final class KeycodeCatalogueTests: XCTestCase {
    // MARK: - The pin: ZMK's published keycode list

    /// Every name ZMK publishes and the value it expands to, in value order.
    ///
    /// Written out rather than computed: a test that derived its expectation from
    /// the tables under test would pass while the tables were wrong.
    private static let published: [(name: String, value: UInt32)] = [
        ("SYSTEM_POWER", 0x10081),
        ("SYS_PWR", 0x10081),
        ("SYSTEM_SLEEP", 0x10082),
        ("SYS_SLEEP", 0x10082),
        ("SYSTEM_WAKE_UP", 0x10083),
        ("SYS_WAKE", 0x10083),
        ("A", 0x70004),
        ("B", 0x70005),
        ("C", 0x70006),
        ("D", 0x70007),
        ("E", 0x70008),
        ("F", 0x70009),
        ("G", 0x7000A),
        ("H", 0x7000B),
        ("I", 0x7000C),
        ("J", 0x7000D),
        ("K", 0x7000E),
        ("L", 0x7000F),
        ("M", 0x70010),
        ("N", 0x70011),
        ("O", 0x70012),
        ("P", 0x70013),
        ("Q", 0x70014),
        ("R", 0x70015),
        ("S", 0x70016),
        ("T", 0x70017),
        ("U", 0x70018),
        ("V", 0x70019),
        ("W", 0x7001A),
        ("X", 0x7001B),
        ("Y", 0x7001C),
        ("Z", 0x7001D),
        ("N1", 0x7001E),
        ("NUMBER_1", 0x7001E),
        ("NUM_1", 0x7001E),
        ("N2", 0x7001F),
        ("NUMBER_2", 0x7001F),
        ("NUM_2", 0x7001F),
        ("N3", 0x70020),
        ("NUMBER_3", 0x70020),
        ("NUM_3", 0x70020),
        ("N4", 0x70021),
        ("NUMBER_4", 0x70021),
        ("NUM_4", 0x70021),
        ("N5", 0x70022),
        ("NUMBER_5", 0x70022),
        ("NUM_5", 0x70022),
        ("N6", 0x70023),
        ("NUMBER_6", 0x70023),
        ("NUM_6", 0x70023),
        ("N7", 0x70024),
        ("NUMBER_7", 0x70024),
        ("NUM_7", 0x70024),
        ("N8", 0x70025),
        ("NUMBER_8", 0x70025),
        ("NUM_8", 0x70025),
        ("N9", 0x70026),
        ("NUMBER_9", 0x70026),
        ("NUM_9", 0x70026),
        ("N0", 0x70027),
        ("NUMBER_0", 0x70027),
        ("NUM_0", 0x70027),
        ("ENTER", 0x70028),
        ("RET", 0x70028),
        ("RETURN", 0x70028),
        ("ESC", 0x70029),
        ("ESCAPE", 0x70029),
        ("BACKSPACE", 0x7002A),
        ("BKSP", 0x7002A),
        ("BSPC", 0x7002A),
        ("TAB", 0x7002B),
        ("SPACE", 0x7002C),
        ("SPC", 0x7002C),
        ("MINUS", 0x7002D),
        ("EQL", 0x7002E),
        ("EQUAL", 0x7002E),
        ("LBKT", 0x7002F),
        ("LEFT_BRACKET", 0x7002F),
        ("RBKT", 0x70030),
        ("RIGHT_BRACKET", 0x70030),
        ("BACKSLASH", 0x70031),
        ("BSLH", 0x70031),
        ("NON_US_HASH", 0x70032),
        ("NUHS", 0x70032),
        ("SCLN", 0x70033),
        ("SEMI", 0x70033),
        ("SEMICOLON", 0x70033),
        ("APOS", 0x70034),
        ("APOSTROPHE", 0x70034),
        ("QUOT", 0x70034),
        ("SINGLE_QUOTE", 0x70034),
        ("SQT", 0x70034),
        ("GRAV", 0x70035),
        ("GRAVE", 0x70035),
        ("CMMA", 0x70036),
        ("COMMA", 0x70036),
        ("DOT", 0x70037),
        ("PERIOD", 0x70037),
        ("FSLH", 0x70038),
        ("SLASH", 0x70038),
        ("CAPS", 0x70039),
        ("CAPSLOCK", 0x70039),
        ("CLCK", 0x70039),
        ("F1", 0x7003A),
        ("F2", 0x7003B),
        ("F3", 0x7003C),
        ("F4", 0x7003D),
        ("F5", 0x7003E),
        ("F6", 0x7003F),
        ("F7", 0x70040),
        ("F8", 0x70041),
        ("F9", 0x70042),
        ("F10", 0x70043),
        ("F11", 0x70044),
        ("F12", 0x70045),
        ("PRINTSCREEN", 0x70046),
        ("PRSC", 0x70046),
        ("PSCRN", 0x70046),
        ("SCLK", 0x70047),
        ("SCROLLLOCK", 0x70047),
        ("SLCK", 0x70047),
        ("PAUS", 0x70048),
        ("PAUSE_BREAK", 0x70048),
        ("INS", 0x70049),
        ("INSERT", 0x70049),
        ("HOME", 0x7004A),
        ("PAGE_UP", 0x7004B),
        ("PGUP", 0x7004B),
        ("PG_UP", 0x7004B),
        ("DEL", 0x7004C),
        ("DELETE", 0x7004C),
        ("END", 0x7004D),
        ("PAGE_DOWN", 0x7004E),
        ("PGDN", 0x7004E),
        ("PG_DN", 0x7004E),
        ("RARW", 0x7004F),
        ("RIGHT", 0x7004F),
        ("RIGHT_ARROW", 0x7004F),
        ("LARW", 0x70050),
        ("LEFT", 0x70050),
        ("LEFT_ARROW", 0x70050),
        ("DARW", 0x70051),
        ("DOWN", 0x70051),
        ("DOWN_ARROW", 0x70051),
        ("UARW", 0x70052),
        ("UP", 0x70052),
        ("UP_ARROW", 0x70052),
        ("KP_NLCK", 0x70053),
        ("KP_NUM", 0x70053),
        ("KP_NUMLOCK", 0x70053),
        ("KDIV", 0x70054),
        ("KP_DIVIDE", 0x70054),
        ("KP_SLASH", 0x70054),
        ("KMLT", 0x70055),
        ("KP_ASTERISK", 0x70055),
        ("KP_MULTIPLY", 0x70055),
        ("KMIN", 0x70056),
        ("KP_MINUS", 0x70056),
        ("KP_SUBTRACT", 0x70056),
        ("KPLS", 0x70057),
        ("KP_PLUS", 0x70057),
        ("KP_ENTER", 0x70058),
        ("KP_N1", 0x70059),
        ("KP_NUMBER_1", 0x70059),
        ("KP_N2", 0x7005A),
        ("KP_NUMBER_2", 0x7005A),
        ("KP_N3", 0x7005B),
        ("KP_NUMBER_3", 0x7005B),
        ("KP_N4", 0x7005C),
        ("KP_NUMBER_4", 0x7005C),
        ("KP_N5", 0x7005D),
        ("KP_NUMBER_5", 0x7005D),
        ("KP_N6", 0x7005E),
        ("KP_NUMBER_6", 0x7005E),
        ("KP_N7", 0x7005F),
        ("KP_NUMBER_7", 0x7005F),
        ("KP_N8", 0x70060),
        ("KP_NUMBER_8", 0x70060),
        ("KP_N9", 0x70061),
        ("KP_NUMBER_9", 0x70061),
        ("KP_N0", 0x70062),
        ("KP_NUMBER_0", 0x70062),
        ("KP_DOT", 0x70063),
        ("NON_US_BACKSLASH", 0x70064),
        ("NON_US_BSLH", 0x70064),
        ("NUBS", 0x70064),
        ("GUI", 0x70065),
        ("K_APP", 0x70065),
        ("K_APPLICATION", 0x70065),
        ("K_CMENU", 0x70065),
        ("K_CONTEXT_MENU", 0x70065),
        ("K_POWER", 0x70066),
        ("K_PWR", 0x70066),
        ("KP_EQUAL", 0x70067),
        ("F13", 0x70068),
        ("F14", 0x70069),
        ("F15", 0x7006A),
        ("F16", 0x7006B),
        ("F17", 0x7006C),
        ("F18", 0x7006D),
        ("F19", 0x7006E),
        ("F20", 0x7006F),
        ("F21", 0x70070),
        ("F22", 0x70071),
        ("F23", 0x70072),
        ("F24", 0x70073),
        ("K_EXEC", 0x70074),
        ("K_EXECUTE", 0x70074),
        ("K_HELP", 0x70075),
        ("K_MENU", 0x70076),
        ("K_SELECT", 0x70077),
        ("K_STOP", 0x70078),
        ("K_AGAIN", 0x70079),
        ("K_REDO", 0x70079),
        ("K_UNDO", 0x7007A),
        ("UNDO", 0x7007A),
        ("CUT", 0x7007B),
        ("K_CUT", 0x7007B),
        ("COPY", 0x7007C),
        ("K_COPY", 0x7007C),
        ("K_PASTE", 0x7007D),
        ("PSTE", 0x7007D),
        ("K_FIND", 0x7007E),
        ("K_MUTE", 0x7007F),
        ("K_VOLUME_UP", 0x70080),
        ("K_VOL_UP", 0x70080),
        ("VOLU", 0x70080),
        ("K_VOLUME_DOWN", 0x70081),
        ("K_VOL_DN", 0x70081),
        ("VOLD", 0x70081),
        ("LCAPS", 0x70082),
        ("LOCKING_CAPS", 0x70082),
        ("LNLCK", 0x70083),
        ("LOCKING_NUM", 0x70083),
        ("LOCKING_SCROLL", 0x70084),
        ("LSLCK", 0x70084),
        ("KP_COMMA", 0x70085),
        ("KP_EQUAL_AS400", 0x70086),
        ("INT1", 0x70087),
        ("INTERNATIONAL_1", 0x70087),
        ("INT_RO", 0x70087),
        ("INT2", 0x70088),
        ("INTERNATIONAL_2", 0x70088),
        ("INT_KANA", 0x70088),
        ("INT_KATAKANAHIRAGANA", 0x70088),
        ("INT3", 0x70089),
        ("INTERNATIONAL_3", 0x70089),
        ("INT_YEN", 0x70089),
        ("INT4", 0x7008A),
        ("INTERNATIONAL_4", 0x7008A),
        ("INT_HENKAN", 0x7008A),
        ("INT5", 0x7008B),
        ("INTERNATIONAL_5", 0x7008B),
        ("INT_MUHENKAN", 0x7008B),
        ("INT6", 0x7008C),
        ("INTERNATIONAL_6", 0x7008C),
        ("INT_KPJPCOMMA", 0x7008C),
        ("INT7", 0x7008D),
        ("INTERNATIONAL_7", 0x7008D),
        ("INT8", 0x7008E),
        ("INTERNATIONAL_8", 0x7008E),
        ("INT9", 0x7008F),
        ("INTERNATIONAL_9", 0x7008F),
        ("LANG1", 0x70090),
        ("LANGUAGE_1", 0x70090),
        ("LANG_HANGEUL", 0x70090),
        ("LANG2", 0x70091),
        ("LANGUAGE_2", 0x70091),
        ("LANG_HANJA", 0x70091),
        ("LANG3", 0x70092),
        ("LANGUAGE_3", 0x70092),
        ("LANG_KATAKANA", 0x70092),
        ("LANG4", 0x70093),
        ("LANGUAGE_4", 0x70093),
        ("LANG_HIRAGANA", 0x70093),
        ("LANG5", 0x70094),
        ("LANGUAGE_5", 0x70094),
        ("LANG_ZENKAKUHANKAKU", 0x70094),
        ("LANG6", 0x70095),
        ("LANGUAGE_6", 0x70095),
        ("LANG7", 0x70096),
        ("LANGUAGE_7", 0x70096),
        ("LANG8", 0x70097),
        ("LANGUAGE_8", 0x70097),
        ("LANG9", 0x70098),
        ("LANGUAGE_9", 0x70098),
        ("ALT_ERASE", 0x70099),
        ("ATTENTION", 0x7009A),
        ("SYSREQ", 0x7009A),
        ("K_CANCEL", 0x7009B),
        ("CLEAR", 0x7009C),
        ("PRIOR", 0x7009D),
        ("RET2", 0x7009E),
        ("RETURN2", 0x7009E),
        ("SEPARATOR", 0x7009F),
        ("OUT", 0x700A0),
        ("OPER", 0x700A1),
        ("CLEAR_AGAIN", 0x700A2),
        ("CRSEL", 0x700A3),
        ("EXSEL", 0x700A4),
        ("CURU", 0x700B4),
        ("KP_LEFT_PARENTHESIS", 0x700B6),
        ("KP_LPAR", 0x700B6),
        ("KP_RIGHT_PARENTHESIS", 0x700B7),
        ("KP_RPAR", 0x700B7),
        ("KSPC", 0x700CD),
        ("KP_CLEAR", 0x700D8),
        ("LCTL", 0x700E0),
        ("LCTRL", 0x700E0),
        ("LEFT_CONTROL", 0x700E0),
        ("LEFT_SHIFT", 0x700E1),
        ("LSFT", 0x700E1),
        ("LSHFT", 0x700E1),
        ("LSHIFT", 0x700E1),
        ("LALT", 0x700E2),
        ("LEFT_ALT", 0x700E2),
        ("LCMD", 0x700E3),
        ("LEFT_COMMAND", 0x700E3),
        ("LEFT_GUI", 0x700E3),
        ("LEFT_META", 0x700E3),
        ("LEFT_WIN", 0x700E3),
        ("LGUI", 0x700E3),
        ("LMETA", 0x700E3),
        ("LWIN", 0x700E3),
        ("RCTL", 0x700E4),
        ("RCTRL", 0x700E4),
        ("RIGHT_CONTROL", 0x700E4),
        ("RIGHT_SHIFT", 0x700E5),
        ("RSFT", 0x700E5),
        ("RSHFT", 0x700E5),
        ("RSHIFT", 0x700E5),
        ("RALT", 0x700E6),
        ("RIGHT_ALT", 0x700E6),
        ("RCMD", 0x700E7),
        ("RGUI", 0x700E7),
        ("RIGHT_COMMAND", 0x700E7),
        ("RIGHT_GUI", 0x700E7),
        ("RIGHT_META", 0x700E7),
        ("RIGHT_WIN", 0x700E7),
        ("RMETA", 0x700E7),
        ("RWIN", 0x700E7),
        ("K_PLAY_PAUSE", 0x700E8),
        ("K_PP", 0x700E8),
        ("K_STOP2", 0x700E9),
        ("K_PREV", 0x700EA),
        ("K_PREVIOUS", 0x700EA),
        ("K_NEXT", 0x700EB),
        ("K_EJECT", 0x700EC),
        ("K_VOLUME_UP2", 0x700ED),
        ("K_VOL_UP2", 0x700ED),
        ("K_VOLUME_DOWN2", 0x700EE),
        ("K_VOL_DN2", 0x700EE),
        ("K_MUTE2", 0x700EF),
        ("K_WWW", 0x700F0),
        ("K_BACK", 0x700F1),
        ("K_FORWARD", 0x700F2),
        ("K_STOP3", 0x700F3),
        ("K_FIND2", 0x700F4),
        ("K_SCROLL_UP", 0x700F5),
        ("K_SCROLL_DOWN", 0x700F6),
        ("K_EDIT", 0x700F7),
        ("K_SLEEP", 0x700F8),
        ("K_COFFEE", 0x700F9),
        ("K_LOCK", 0x700F9),
        ("K_SCREENSAVER", 0x700F9),
        ("K_REFRESH", 0x700FA),
        ("K_CALC", 0x700FB),
        ("K_CALCULATOR", 0x700FB),
        ("C_POWER", 0xC0030),
        ("C_PWR", 0xC0030),
        ("C_RESET", 0xC0031),
        ("C_SLEEP", 0xC0032),
        ("C_SLEEP_MODE", 0xC0034),
        ("C_MENU", 0xC0040),
        ("C_MENU_PICK", 0xC0041),
        ("C_MENU_SELECT", 0xC0041),
        ("C_MENU_UP", 0xC0042),
        ("C_MENU_DOWN", 0xC0043),
        ("C_MENU_LEFT", 0xC0044),
        ("C_MENU_RIGHT", 0xC0045),
        ("C_MENU_ESC", 0xC0046),
        ("C_MENU_ESCAPE", 0xC0046),
        ("C_MENU_INC", 0xC0047),
        ("C_MENU_INCREASE", 0xC0047),
        ("C_MENU_DEC", 0xC0048),
        ("C_MENU_DECREASE", 0xC0048),
        ("C_DATA_ON_SCREEN", 0xC0060),
        ("C_CAPTIONS", 0xC0061),
        ("C_SUBTITLES", 0xC0061),
        ("C_SNAPSHOT", 0xC0065),
        ("C_PIP", 0xC0067),
        ("C_RED", 0xC0069),
        ("C_RED_BUTTON", 0xC0069),
        ("C_GREEN", 0xC006A),
        ("C_GREEN_BUTTON", 0xC006A),
        ("C_BLUE", 0xC006B),
        ("C_BLUE_BUTTON", 0xC006B),
        ("C_YELLOW", 0xC006C),
        ("C_YELLOW_BUTTON", 0xC006C),
        ("C_ASPECT", 0xC006D),
        ("C_BRIGHTNESS_INC", 0xC006F),
        ("C_BRI_INC", 0xC006F),
        ("C_BRI_UP", 0xC006F),
        ("C_BRIGHTNESS_DEC", 0xC0070),
        ("C_BRI_DEC", 0xC0070),
        ("C_BRI_DN", 0xC0070),
        ("C_BACKLIGHT_TOGGLE", 0xC0072),
        ("C_BKLT_TOG", 0xC0072),
        ("C_BRIGHTNESS_MINIMUM", 0xC0073),
        ("C_BRI_MIN", 0xC0073),
        ("C_BRIGHTNESS_MAXIMUM", 0xC0074),
        ("C_BRI_MAX", 0xC0074),
        ("C_BRIGHTNESS_AUTO", 0xC0075),
        ("C_BRI_AUTO", 0xC0075),
        ("C_MEDIA_STEP", 0xC0082),
        ("C_MODE_STEP", 0xC0082),
        ("C_CHAN_LAST", 0xC0083),
        ("C_RECALL_LAST", 0xC0083),
        ("C_MEDIA_COMPUTER", 0xC0088),
        ("C_MEDIA_TV", 0xC0089),
        ("C_MEDIA_WWW", 0xC008A),
        ("C_MEDIA_DVD", 0xC008B),
        ("C_MEDIA_PHONE", 0xC008C),
        ("C_MEDIA_GUIDE", 0xC008D),
        ("C_MEDIA_VIDEOPHONE", 0xC008E),
        ("C_MEDIA_GAMES", 0xC008F),
        ("C_MEDIA_MESSAGES", 0xC0090),
        ("C_MEDIA_CD", 0xC0091),
        ("C_MEDIA_VCR", 0xC0092),
        ("C_MEDIA_TUNER", 0xC0093),
        ("C_QUIT", 0xC0094),
        ("C_HELP", 0xC0095),
        ("C_MEDIA_TAPE", 0xC0096),
        ("C_MEDIA_CABLE", 0xC0097),
        ("C_MEDIA_SATELLITE", 0xC0098),
        ("C_MEDIA_HOME", 0xC009A),
        ("C_CHANNEL_INC", 0xC009C),
        ("C_CHAN_INC", 0xC009C),
        ("C_CHANNEL_DEC", 0xC009D),
        ("C_CHAN_DEC", 0xC009D),
        ("C_MEDIA_VCR_PLUS", 0xC00A0),
        ("C_PLAY", 0xC00B0),
        ("C_PAUSE", 0xC00B1),
        ("C_REC", 0xC00B2),
        ("C_RECORD", 0xC00B2),
        ("C_FAST_FORWARD", 0xC00B3),
        ("C_FF", 0xC00B3),
        ("C_REWIND", 0xC00B4),
        ("C_RW", 0xC00B4),
        ("C_NEXT", 0xC00B5),
        ("M_NEXT", 0xC00B5),
        ("C_PREV", 0xC00B6),
        ("C_PREVIOUS", 0xC00B6),
        ("M_PREV", 0xC00B6),
        ("C_STOP", 0xC00B7),
        ("M_STOP", 0xC00B7),
        ("C_EJECT", 0xC00B8),
        ("M_EJCT", 0xC00B8),
        ("C_RANDOM_PLAY", 0xC00B9),
        ("C_SHUFFLE", 0xC00B9),
        ("C_REPEAT", 0xC00BC),
        ("C_SLOW2", 0xC00BF),
        ("C_SLOW_TRACKING", 0xC00BF),
        ("C_STOP_EJECT", 0xC00CC),
        ("C_PLAY_PAUSE", 0xC00CD),
        ("C_PP", 0xC00CD),
        ("M_PLAY", 0xC00CD),
        ("C_VOICE_COMMAND", 0xC00CF),
        ("C_MUTE", 0xC00E2),
        ("M_MUTE", 0xC00E2),
        ("C_BASS_BOOST", 0xC00E5),
        ("C_VOLUME_UP", 0xC00E9),
        ("C_VOL_UP", 0xC00E9),
        ("M_VOLU", 0xC00E9),
        ("C_VOLUME_DOWN", 0xC00EA),
        ("C_VOL_DN", 0xC00EA),
        ("M_VOLD", 0xC00EA),
        ("C_SLOW", 0xC00F5),
        ("C_ALTERNATE_AUDIO_INCREMENT", 0xC0173),
        ("C_ALT_AUDIO_INC", 0xC0173),
        ("C_AL_CCC", 0xC0183),
        ("C_AL_WORD", 0xC0184),
        ("C_AL_TEXT_EDITOR", 0xC0185),
        ("C_AL_SHEET", 0xC0186),
        ("C_AL_SPREADSHEET", 0xC0186),
        ("C_AL_GRAPHICS_EDITOR", 0xC0187),
        ("C_AL_PRESENTATION", 0xC0188),
        ("C_AL_DATABASE", 0xC0189),
        ("C_AL_DB", 0xC0189),
        ("C_AL_EMAIL", 0xC018A),
        ("C_AL_MAIL", 0xC018A),
        ("C_AL_NEWS", 0xC018B),
        ("C_AL_VOICEMAIL", 0xC018C),
        ("C_AL_ADDRESS_BOOK", 0xC018D),
        ("C_AL_CONTACTS", 0xC018D),
        ("C_AL_CAL", 0xC018E),
        ("C_AL_CALENDAR", 0xC018E),
        ("C_AL_TASK_MANAGER", 0xC018F),
        ("C_AL_JOURNAL", 0xC0190),
        ("C_AL_FINANCE", 0xC0191),
        ("C_AL_CALC", 0xC0192),
        ("C_AL_CALCULATOR", 0xC0192),
        ("C_AL_AV_CAPTURE_PLAYBACK", 0xC0193),
        ("C_AL_MY_COMPUTER", 0xC0194),
        ("C_AL_WWW", 0xC0196),
        ("C_AL_CHAT", 0xC0199),
        ("C_AL_NETWORK_CHAT", 0xC0199),
        ("C_AL_LOGOFF", 0xC019C),
        ("C_AL_COFFEE", 0xC019E),
        ("C_AL_LOCK", 0xC019E),
        ("C_AL_SCREENSAVER", 0xC019E),
        ("C_AL_CONTROL_PANEL", 0xC019F),
        ("C_AL_SELECT_TASK", 0xC01A2),
        ("C_AL_NEXT_TASK", 0xC01A3),
        ("C_AL_PREVIOUS_TASK", 0xC01A4),
        ("C_AL_PREV_TASK", 0xC01A4),
        ("C_AL_HELP", 0xC01A6),
        ("C_AL_DOCS", 0xC01A7),
        ("C_AL_DOCUMENTS", 0xC01A7),
        ("C_AL_SPELL", 0xC01AB),
        ("C_AL_SPELLCHECK", 0xC01AB),
        ("C_AL_KEYBOARD_LAYOUT", 0xC01AE),
        ("C_AL_SCREEN_SAVER", 0xC01B1),
        ("C_AL_FILES", 0xC01B4),
        ("C_AL_FILE_BROWSER", 0xC01B4),
        ("C_AL_IMAGES", 0xC01B6),
        ("C_AL_IMAGE_BROWSER", 0xC01B6),
        ("C_AL_AUDIO", 0xC01B7),
        ("C_AL_AUDIO_BROWSER", 0xC01B7),
        ("C_AL_MUSIC", 0xC01B7),
        ("C_AL_MOVIES", 0xC01B8),
        ("C_AL_MOVIE_BROWSER", 0xC01B8),
        ("C_AL_IM", 0xC01BC),
        ("C_AL_INSTANT_MESSAGING", 0xC01BC),
        ("C_AL_OEM_FEATURES", 0xC01BD),
        ("C_AL_TIPS", 0xC01BD),
        ("C_AL_TUTORIAL", 0xC01BD),
        ("C_AC_NEW", 0xC0201),
        ("C_AC_OPEN", 0xC0202),
        ("C_AC_CLOSE", 0xC0203),
        ("C_AC_EXIT", 0xC0204),
        ("C_AC_SAVE", 0xC0207),
        ("C_AC_PRINT", 0xC0208),
        ("C_AC_PROPERTIES", 0xC0209),
        ("C_AC_PROPS", 0xC0209),
        ("C_AC_UNDO", 0xC021A),
        ("C_AC_COPY", 0xC021B),
        ("C_AC_CUT", 0xC021C),
        ("C_AC_PASTE", 0xC021D),
        ("C_AC_FIND", 0xC021F),
        ("C_AC_SEARCH", 0xC0221),
        ("C_AC_GOTO", 0xC0222),
        ("C_AC_HOME", 0xC0223),
        ("C_AC_BACK", 0xC0224),
        ("C_AC_FORWARD", 0xC0225),
        ("C_AC_STOP", 0xC0226),
        ("C_AC_REFRESH", 0xC0227),
        ("C_AC_BOOKMARKS", 0xC022A),
        ("C_AC_FAVORITES", 0xC022A),
        ("C_AC_FAVOURITES", 0xC022A),
        ("C_AC_ZOOM_IN", 0xC022D),
        ("C_AC_ZOOM_OUT", 0xC022E),
        ("C_AC_ZOOM", 0xC022F),
        ("C_AC_VIEW_TOGGLE", 0xC0232),
        ("C_AC_SCROLL_UP", 0xC0233),
        ("C_AC_SCROLL_DOWN", 0xC0234),
        ("C_AC_EDIT", 0xC023D),
        ("C_AC_CANCEL", 0xC025F),
        ("C_AC_INS", 0xC0269),
        ("C_AC_INSERT", 0xC0269),
        ("C_AC_DEL", 0xC026A),
        ("C_AC_REDO", 0xC0279),
        ("C_AC_REPLY", 0xC0289),
        ("C_AC_FORWARD_MAIL", 0xC028B),
        ("C_AC_SEND", 0xC028C),
        ("C_AC_NEXT_KEYBOARD_LAYOUT_SELECT", 0xC029D),
        ("GLOBE", 0xC029D),
        ("C_AC_DESKTOP_SHOW_ALL_WINDOWS", 0xC029F),
        ("C_AC_DESKTOP_SHOW_ALL_APPLICATIONS", 0xC02A2),
        ("C_KBIA_PREV", 0xC02C7),
        ("C_KEYBOARD_INPUT_ASSIST_PREVIOUS", 0xC02C7),
        ("C_KBIA_NEXT", 0xC02C8),
        ("C_KEYBOARD_INPUT_ASSIST_NEXT", 0xC02C8),
        ("C_KBIA_PREV_GRP", 0xC02C9),
        ("C_KEYBOARD_INPUT_ASSIST_PREVIOUS_GROUP", 0xC02C9),
        ("C_KBIA_NEXT_GRP", 0xC02CA),
        ("C_KEYBOARD_INPUT_ASSIST_NEXT_GROUP", 0xC02CA),
        ("C_KBIA_ACCEPT", 0xC02CB),
        ("C_KEYBOARD_INPUT_ASSIST_ACCEPT", 0xC02CB),
        ("C_KBIA_CANCEL", 0xC02CC),
        ("C_KEYBOARD_INPUT_ASSIST_CANCEL", 0xC02CC),
        ("BANG", 0x207001E),
        ("EXCL", 0x207001E),
        ("EXCLAMATION", 0x207001E),
        ("AT", 0x207001F),
        ("ATSN", 0x207001F),
        ("AT_SIGN", 0x207001F),
        ("HASH", 0x2070020),
        ("POUND", 0x2070020),
        ("DLLR", 0x2070021),
        ("DOLLAR", 0x2070021),
        ("PERCENT", 0x2070022),
        ("PRCNT", 0x2070022),
        ("PRCT", 0x2070022),
        ("CARET", 0x2070023),
        ("CRRT", 0x2070023),
        ("AMPERSAND", 0x2070024),
        ("AMPS", 0x2070024),
        ("ASTERISK", 0x2070025),
        ("ASTRK", 0x2070025),
        ("STAR", 0x2070025),
        ("LEFT_PARENTHESIS", 0x2070026),
        ("LPAR", 0x2070026),
        ("LPRN", 0x2070026),
        ("RIGHT_PARENTHESIS", 0x2070027),
        ("RPAR", 0x2070027),
        ("RPRN", 0x2070027),
        ("UNDER", 0x207002D),
        ("UNDERSCORE", 0x207002D),
        ("PLUS", 0x207002E),
        ("LBRC", 0x207002F),
        ("LCUR", 0x207002F),
        ("LEFT_BRACE", 0x207002F),
        ("RBRC", 0x2070030),
        ("RCUR", 0x2070030),
        ("RIGHT_BRACE", 0x2070030),
        ("PIPE", 0x2070031),
        ("TILDE2", 0x2070032),
        ("COLN", 0x2070033),
        ("COLON", 0x2070033),
        ("DOUBLE_QUOTES", 0x2070034),
        ("DQT", 0x2070034),
        ("TILD", 0x2070035),
        ("TILDE", 0x2070035),
        ("LABT", 0x2070036),
        ("LESS_THAN", 0x2070036),
        ("LT", 0x2070036),
        ("GREATER_THAN", 0x2070037),
        ("GT", 0x2070037),
        ("RABT", 0x2070037),
        ("QMARK", 0x2070038),
        ("QUESTION", 0x2070038),
        ("CLEAR2", 0x2070053),
        ("PIPE2", 0x2070064),
    ]

    /// Every keycode ZMK publishes is a row here, with both spellings and every
    /// name it answers to.
    ///
    /// This is the completeness pin the ticket asks for: 644 published names over
    /// 373 keycodes, each one resolving to the value ZMK's headers give it. A
    /// keycode upstream adds arrives as a failing assertion here rather than as a
    /// keycap full of hex on someone's keyboard.
    func testEveryKeycodeZMKPublishesIsNamed() {
        XCTAssertEqual(Self.published.count, 644, "ZMK publishes 644 keycode names")
        XCTAssertEqual(KeycodeCatalogue.entries.count, 373, "which are 373 distinct keycodes")

        for (name, value) in Self.published {
            guard let entry = KeycodeCatalogue.entry(for: value) else {
                XCTFail("\(name) (0x\(String(value, radix: 16, uppercase: true))) has no catalogue row")
                continue
            }
            XCTAssertEqual(entry.usage, value, "\(name) resolves to its own row")
            XCTAssertFalse(entry.short.isEmpty, "\(name) has a short spelling")
            XCTAssertFalse(entry.plain.isEmpty, "\(name) has a plain spelling")
            XCTAssertTrue(
                entry.aliases.contains(name),
                "\(name) is one of the names 0x\(String(value, radix: 16, uppercase: true)) answers to"
            )
        }
    }

    /// The shifted aliases are rows of their own, and each one is the keycode ZMK
    /// publishes for it: `EXCLAMATION` is `0x0207001E`, `LS(NUMBER_1)`.
    func testTheShiftedAliasesAreKeycodesInTheirOwnRight() {
        XCTAssertEqual(KeycodeCatalogue.shifted.count, 24, "ZMK publishes 24 shifted aliases")

        for (id, spelling) in KeycodeCatalogue.shifted {
            let wrapped = HIDUsage.wrapping(
                HIDUsage.usage(page: HIDUsage.keyboardPage, id: id),
                in: HIDModifier.leftShift.rawValue
            )
            XCTAssertEqual(
                KeycodeCatalogue.entry(for: wrapped)?.spelling,
                spelling,
                "shift plus 0x\(String(id, radix: 16, uppercase: true)) is the alias's own row"
            )
            XCTAssertEqual(
                HIDUsageName.label(wrapped),
                spelling.short,
                "and the wrapped value reads as the alias"
            )
        }
    }

    // MARK: - The defect the ticket names: `&kp K_PP` was hex

    /// The Temper's play/pause key. `K_PP` is ZMK's keyboard-page extension
    /// `0xE8`, so firmware sends `0x700E8`; before this catalogue it rendered as
    /// that number on the keycap.
    func testTheTemperPlayPauseKeyIsNamedEverywhereABindingIsDescribed() throws {
        let usage: UInt32 = 0x700E8

        XCTAssertEqual(HIDUsageName.label(usage), "Play/Pause", "on the keycap")
        XCTAssertEqual(HIDUsageName.sentence(usage), "Play/Pause", "in a sentence")
        XCTAssertNil(HIDUsageName.technical(usage), "and nothing about it is unexplained")

        let keycap = BindingLabel.keycap(
            for: BindingValue(behaviorID: 0, param1: usage, param2: 0),
            position: 0,
            behaviours: [0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage])],
            layerNames: [0: "KEY"]
        )
        XCTAssertEqual(keycap.primary, "Play/Pause")
        XCTAssertEqual(keycap.secondary, "KP")
        XCTAssertEqual(keycap.accessibility, "Key 0, Play/Pause, KP, Key Press")

        let behaviours: [UInt32: BehaviourMetadata] = [
            0: BehaviourMetadata(
                id: 0,
                displayName: "Key Press",
                parameters: [
                    BehaviourParameter(
                        name: "Key",
                        domains: [.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)]
                    ),
                ]
            ),
        ]
        XCTAssertEqual(
            BindingPhrase.phrase(
                for: BindingValue(behaviorID: 0, param1: usage, param2: 0),
                behaviours: behaviours,
                layerNames: [0: "KEY"]
            ),
            "Play/Pause"
        )
    }

    /// The bare spelling names the same key: 0xE8 is not one of the flat
    /// numbering's consumer ids, so it is the keyboard page's Play/Pause.
    func testTheBarePlayPauseIdNamesTheSameKey() {
        XCTAssertEqual(HIDUsageName.label(0xE8), "Play/Pause")
        XCTAssertEqual(HIDUsageName.label(0x700E8), HIDUsageName.label(0xE8))
    }

    // MARK: - Modifier wrapping

    /// ZMK's `APPLY_MODS`: shift plus `1` is `!`, because `EXCLAMATION` *is*
    /// `LS(NUMBER_1)` in ZMK's own headers.
    func testShiftPlusADigitReadsAsTheCharacterItTypes() {
        let shiftOne = HIDUsage.wrapping(0x7001E, in: HIDModifier.leftShift.rawValue)

        XCTAssertEqual(shiftOne, 0x0207001E, "the spelling ZMK's `EXCL` expands to")
        XCTAssertEqual(HIDUsageName.label(shiftOne), "!", "not `1`, and not `LS(1)`")
        XCTAssertEqual(HIDUsageName.sentence(shiftOne), "Exclamation Mark")

        XCTAssertEqual(
            HIDUsageName.label(HIDUsage.wrapping(0x1E, in: HIDModifier.leftShift.rawValue)),
            "!",
            "the bare spelling decodes the same way"
        )
        XCTAssertEqual(HIDUsageName.label(0x0207002F), "{", "LS(LEFT_BRACKET) is a left brace")
        XCTAssertEqual(HIDUsageName.sentence(0x02070038), "Question Mark")
    }

    /// Any other wrapping reads as the keymap's own form and as words: `&kp LC(A)`
    /// is `LC(A)` on a keycap and `Left Control + A` in a sentence.
    func testAnyOtherWrappingReadsAsTheWrappingAndItsKey() {
        let controlA = HIDUsage.wrapping(0x70004, in: HIDModifier.leftControl.rawValue)

        XCTAssertEqual(controlA, 0x01070004)
        XCTAssertEqual(HIDUsageName.label(controlA, display: .text), "LC(A)")
        XCTAssertEqual(HIDUsageName.sentence(controlA, display: .text), "Left Control + A")
        XCTAssertTrue(HIDUsageName.isNamed(controlA))

        let controlShiftOne = HIDUsage.wrapping(
            0x7001E,
            in: HIDModifier.leftControl.rawValue | HIDModifier.leftShift.rawValue
        )
        XCTAssertEqual(
            HIDUsageName.label(controlShiftOne, display: .text),
            "LC+LS(1)",
            "a mask of two modifiers keeps both, in ZMK's declaration order"
        )

        XCTAssertEqual(
            HIDUsageName.label(
                HIDUsage.wrapping(0x7003A, in: HIDModifier.leftShift.rawValue),
                display: .text
            ),
            "LS(F1)",
            "a shifted key with no alias keeps the macro form"
        )
    }

    /// A wrapped usage the catalogue cannot name keeps the whole value, wrapping
    /// and all — the device's own number, never a masked guess.
    func testAWrappedUnknownUsageShowsTheWholeValue() {
        XCTAssertEqual(
            HIDUsageName.label(HIDUsage.wrapping(0x700A5, in: HIDModifier.leftControl.rawValue)),
            "Unknown usage"
        )
        XCTAssertEqual(
            HIDUsageName.technical(HIDUsage.wrapping(0x700A5, in: HIDModifier.leftControl.rawValue)),
            "0x10700A5"
        )
    }

    // MARK: - Page-aware bare-id lookup

    /// The collision this ticket exists to fix, in one test.
    ///
    /// ZMK's pages overlap, and the full keyboard page makes the overlap real:
    /// 0xE9 is ZMK's Stop extension *and* Volume Up, 0x70 is F21 *and* Brightness
    /// Down, 0xCD is Keypad Space *and* Play/Pause, 0xB6 is Keypad Left
    /// Parenthesis *and* Previous Track, 0xE2 is Left Alt *and* Mute. A bare id is
    /// the flat numbering the Synthetic Temper writes, and it spends
    /// `bareConsumerIDs` on the consumer page — so a bare consumer usage is never
    /// read as a keyboard key, and a page-prefixed one always is.
    func testABareConsumerUsageIsNeverReadAsAKeyboardKey() {
        let collisions: [(bare: UInt32, consumer: String, keyboard: String)] = [
            (0xE9, "VOL+", "STOP"),
            (0xEA, "VOL-", "PREV"),
            (0x70, "BRI-", "F21"),
            (0x6F, "BRI+", "F20"),
            (0xCD, "PLAY", "KPSPC"),
            (0xB6, "PREV", "KP("),
            (0xB7, "STOP", "KP)"),
        ]

        for (bare, consumer, keyboard) in collisions {
            XCTAssertEqual(
                HIDUsageName.label(bare), consumer,
                "bare 0x\(String(bare, radix: 16, uppercase: true)) is the consumer usage"
            )
            XCTAssertEqual(
                HIDUsageName.label(HIDUsage.usage(page: HIDUsage.keyboardPage, id: bare)), keyboard,
                "and the keyboard page's own usage is still reachable, page-prefixed"
            )
            XCTAssertNotEqual(
                HIDUsageName.label(bare), keyboard,
                "the old collision: a bare consumer id read as a keyboard key"
            )
        }
    }

    /// 0xE2 is Left Alt bare — the flat numbering has no room for Mute — and Mute
    /// is spelled page-prefixed. This is the one collision that stays ambiguous,
    /// and the demo keyboard's mod-taps depend on it reading as a modifier.
    func testABareModifierIdStaysAModifier() {
        XCTAssertEqual(HIDUsageName.label(0xE2, display: .text), "LALT")
        XCTAssertEqual(HIDUsageName.label(0x0C00E2), "MUTE")
        XCTAssertEqual(HIDUsageName.sentence(0x0C00E2), "Mute")
    }

    /// The ids the flat numbering spends on the consumer page are the Synthetic
    /// Temper's own media keys, so the demo keyboard names them exactly as before.
    func testTheDemoKeyboardsMediaKeysAreNamedAsBefore() {
        XCTAssertEqual(KeycodeCatalogue.bareConsumerIDs, [0x6F, 0x70, 0xB5, 0xB6, 0xB7, 0xCD, 0xE9, 0xEA])

        // The Synthetic Temper's `Keycode` cases, bare.
        XCTAssertEqual(HIDUsageName.label(Keycode.brightnessUp.rawValue), "BRI+")
        XCTAssertEqual(HIDUsageName.label(Keycode.brightnessDown.rawValue), "BRI-")
        XCTAssertEqual(HIDUsageName.label(Keycode.playPause.rawValue), "PLAY")
        XCTAssertEqual(HIDUsageName.label(Keycode.volumeUp.rawValue), "VOL+")
        XCTAssertEqual(HIDUsageName.label(Keycode.volumeDown.rawValue), "VOL-")
    }

    /// A page this client has no names for yields nothing rather than a masked
    /// guess: 0x10009 is Generic Desktop 0x09, which ZMK does not name.
    func testAnUnnamedPageIsNotNamedFromAnotherPagesTable() {
        XCTAssertFalse(HIDUsageName.isNamed(0x10009))
        XCTAssertEqual(HIDUsageName.label(0x10009), "Unknown usage")
        XCTAssertEqual(HIDUsageName.technical(0x10009), "0x10009")

        XCTAssertTrue(HIDUsageName.isNamed(0x10081), "the three generic-desktop power keys are named")
        XCTAssertEqual(HIDUsageName.sentence(0x10081), "System Power Down")
    }

    /// The same rule, applied where a value is *chosen*: a bare-speaking device is
    /// offered only keycodes its spelling can carry, and every option it is
    /// offered reads back as the name it was offered under. A keyboard-page F20
    /// has no bare spelling — 0x6F is Brightness Up in the flat numbering — so it
    /// is not offered, and offering it would have been a keycap that changed name
    /// the moment it was written.
    func testABareDeviceIsOnlyOfferedKeycodesItsSpellingCanExpress() {
        let editor = BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)
        let bare = editor.options(layerIDs: [], layerNames: [:])

        XCTAssertTrue(bare.contains(BehaviourParameterOption(value: 0x6F, label: "BRI+")))
        XCTAssertFalse(bare.contains { $0.value == 0x6F && $0.label == "F20" }, "F20 has no bare spelling")
        XCTAssertFalse(bare.contains { $0.label == "F20" }, "and is not offered under another value")
        XCTAssertEqual(
            bare.filter { $0.value == 0x30 }.map(\.label), ["]"],
            "0x30 is the keyboard page's `]`, and never the consumer page's Power"
        )
        XCTAssertEqual(
            bare.map(\.value).count, Set(bare.map(\.value)).count,
            "and no value is offered twice"
        )
        XCTAssertTrue(bare.contains(BehaviourParameterOption(value: 0xE9, label: "VOL+")))

        for option in bare {
            XCTAssertEqual(
                HIDUsageName.label(option.value), option.label,
                "\(option.label) (0x\(String(option.value, radix: 16, uppercase: true))) reads back as itself"
            )
        }

        let paged = editor.options(layerIDs: [], layerNames: [:], usageEncoding: .pagePrefixed)
        XCTAssertTrue(
            paged.contains(BehaviourParameterOption(value: 0x7006F, label: "F20")),
            "a page-prefixed device is offered the keyboard page's F20"
        )
        for option in paged {
            XCTAssertEqual(HIDUsageName.label(option.value), option.label)
        }
    }

    // MARK: - Unknown usages

    /// An unknown usage says so, and the raw value rides beside it as technical
    /// micro copy. Hex is never the primary label.
    func testAnUnknownUsageReadsAsUnknownWithItsValueBesideIt() {
        // 0xA5 is unassigned on the keyboard page, and not one of the flat
        // numbering's consumer ids.
        XCTAssertFalse(HIDUsageName.isNamed(0xA5))
        XCTAssertEqual(HIDUsageName.label(0xA5), "Unknown usage")
        XCTAssertEqual(HIDUsageName.sentence(0xA5), "Unknown usage")
        XCTAssertEqual(HIDUsageName.technical(0xA5), "0xA5", "the value the device sent")
        XCTAssertEqual(HIDUsageName.technical(0x700A5), "0x700A5")
        XCTAssertNil(HIDUsageName.technical(0x14), "a named usage has nothing to explain")

        XCTAssertEqual(HIDUsageName.short(0xA5), "0xA5", "the technical spelling is still the hex")
        XCTAssertEqual(HIDUsageName.plain(0xA5), "0xA5")

        let keycap = BindingLabel.keycap(
            for: BindingValue(behaviorID: 0, param1: 0x700A5, param2: 0),
            position: 3,
            behaviours: [0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage])],
            layerNames: [:]
        )
        XCTAssertEqual(keycap.primary, "Unknown usage", "never hex on the big line")
        XCTAssertEqual(keycap.secondary, "KP")
        XCTAssertEqual(keycap.technicalDetail, "0x700A5", "the raw value, in micro copy")
        XCTAssertEqual(keycap.microCopy, "KP 0x700A5")
        XCTAssertEqual(keycap.accessibility, "Key 3, Unknown usage 0x700A5, KP, Key Press")
    }

    /// 0x9F used to be this file's example of an unnamed usage. It is not one any
    /// more: it is `SEPARATOR` on the keyboard page, and the completed page names
    /// it — which is the whole point of the ticket.
    func testTheKeyboardPageNowNamesTheKeysItUsedToShowAsHex() {
        XCTAssertEqual(HIDUsageName.label(0x9F), "SEP")
        XCTAssertEqual(HIDUsageName.sentence(0x9F), "Separator")
        XCTAssertEqual(HIDUsageName.label(0x700FF), "Unknown usage", "0xFF is still unassigned")
    }

    // MARK: - Grouping and search-alias data, ready for the Key Selector

    /// Every keycode is filed under exactly one group, and the groups the spec
    /// names are all populated.
    func testEveryKeycodeBelongsToAGroup() {
        XCTAssertEqual(KeycodeCatalogue.entries.count, 373)
        XCTAssertEqual(
            KeycodeCatalogue.entries.map(\.usage).count,
            Set(KeycodeCatalogue.entries.map(\.usage)).count,
            "no keycode is listed twice"
        )

        for group in KeycodeCatalogue.Group.allCases {
            XCTAssertFalse(
                KeycodeCatalogue.entries(in: group).isEmpty,
                "\(group.title) has keycodes in it"
            )
        }

        XCTAssertEqual(KeycodeCatalogue.entries(in: .letters).count, 26)
        XCTAssertEqual(KeycodeCatalogue.entries(in: .digits).count, 10)
        XCTAssertEqual(KeycodeCatalogue.entries(in: .function).count, 24, "F1–F24")
        XCTAssertEqual(KeycodeCatalogue.entries(in: .modifiers).count, 8)
        XCTAssertEqual(
            KeycodeCatalogue.entries(in: .function).map(\.short),
            (1...24).map { "F\($0)" }
        )
        XCTAssertTrue(
            KeycodeCatalogue.entries(in: .keypad).contains { $0.short == "KP1" },
            "the keypad is offered"
        )
    }

    /// Search matches the words a keymap owner already knows: the spellings in
    /// their keymap, and the words their OS uses.
    func testSearchFindsKeycodesByEverySpellingAndAlias() {
        func shorts(_ query: String) -> [String] {
            KeycodeCatalogue.search(query).map(\.short)
        }

        XCTAssertTrue(shorts("cmd").contains("LGUI"), "\"cmd\" finds the GUI key")
        XCTAssertTrue(shorts("win").contains("RGUI"), "\"win\" finds it too")
        XCTAssertTrue(shorts("play").contains("Play/Pause"), "\"play\" finds the play/pause keycodes")
        XCTAssertTrue(shorts("play").contains("PLAY"))
        XCTAssertTrue(shorts("vol+").contains("VOL+"), "the short spelling matches")
        XCTAssertTrue(shorts("volume up").contains("VOL+"), "and so does the plain one")
        XCTAssertTrue(shorts("C_VOL_UP").contains("VOL+"), "and the name in the keymap")
        XCTAssertTrue(shorts("M_VOLU").contains("VOL+"), "including ZMK's consumer aliases")
        XCTAssertTrue(shorts("KP_N1").contains("KP1"), "the keypad's long names")
        XCTAssertEqual(KeycodeCatalogue.search("").count, 373, "an empty search is the whole list")
        XCTAssertTrue(KeycodeCatalogue.search("qqqzzz").isEmpty)
    }

    /// Every row's short spelling is a name, not a number: the catalogue is what
    /// makes hex unnecessary, so no row may fall back to it.
    func testNoShortSpellingIsHex() {
        for entry in KeycodeCatalogue.entries {
            XCTAssertFalse(
                entry.short.hasPrefix("0x"),
                "\(entry.aliases.first ?? "?") has no short spelling of its own"
            )
        }
    }
}
