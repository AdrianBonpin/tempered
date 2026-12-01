import Darwin

/// The tty line discipline a Frame-bearing serial port needs: raw, 8-bit, no
/// translation.
///
/// ## Why this exists at all
///
/// CDC-ACM is a byte pipe, and the device ignores line coding — so **the baud
/// rate is irrelevant**, and Tempered deliberately does not choose one (whatever
/// the port was left at is kept). What is *not* irrelevant is the kernel's tty
/// layer in front of it: a tty left in its default canonical mode eats binary
/// bytes. It buffers until a newline that a Frame never contains, expands `\n`
/// into `\r\n` on the way out, and echoes input back — a Framed protobuf
/// conversation cannot survive any of that, and the firmware has no idea it
/// happened.
///
/// So the port is put in raw mode. The rule is a pure function of the current
/// attributes, which means the one part of opening a serial port that could be
/// wrong silently is testable without a tty: a test states the flags a default
/// tty carries and asserts both what raw mode clears and what it deliberately
/// keeps (the speed, so a real UART would still be usable).
enum SerialLineDiscipline {
    /// The attributes to install on `current` for binary traffic.
    ///
    /// `cfmakeraw` does most of it — it clears `BRKINT`/`PARMRK`/`ISTRIP`/
    /// `INLCR`/`IGNCR`/`ICRNL`/`IXON` (input), `OPOST` (output) and `ECHO`/
    /// `ECHONL`/`ICANON`/`ISIG`/`IEXTEN` (local), and selects 8-bit characters
    /// with no parity — but the flags are then stated **explicitly**, because
    /// Darwin's `cfmakeraw` is a different list from the portable `stty raw` and
    /// from other systems': it leaves `IGNBRK`, `IXOFF`, `IMAXBEL` and `INPCK`
    /// alone, and a port should not depend on which libc cleared which flag.
    ///
    /// What it leaves alone is the port speed, which is kept because a speed of 0
    /// on a real UART would be a fault, and on CDC-ACM it is ignored either way —
    /// the device does not care what baud rate a byte pipe claims.
    ///
    /// Three flags are then set, all required to receive anything: `CREAD`
    /// (enable the receiver — a zeroed attribute block has it off, and without it
    /// reads return `EIO`), `CLOCAL` (ignore modem control lines: no `DCD` on a USB
    /// CDC-ACM port to wait for, and no dial-in semantics), and `CS8`.
    ///
    /// `VMIN`/`VTIME` are 1 and 0 — one byte minimum, no inter-byte timer, which
    /// is the "return as soon as there is something" setting a reader that loops
    /// wants.
    static func raw(_ current: termios) -> termios {
        var attributes = current
        cfmakeraw(&attributes)
        attributes.c_iflag &= ~tcflag_t(
            IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON | IXOFF | IMAXBEL | INPCK
        )
        attributes.c_oflag &= ~tcflag_t(OPOST)
        attributes.c_lflag &= ~tcflag_t(ICANON | ECHO | ECHOE | ECHONL | ISIG | IEXTEN)
        attributes.c_cflag &= ~tcflag_t(CSIZE | PARENB | CSTOPB | CRTSCTS)
        attributes.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        withUnsafeMutableBytes(of: &attributes.c_cc) { bytes in
            bytes[Int(VMIN)] = 1
            bytes[Int(VTIME)] = 0
        }
        return attributes
    }

    /// Whether these attributes are the raw set above — the check `raw` cannot
    /// make about itself, and the one a test asserts against.
    ///
    /// Canonical mode and echo are the two that break a Frame; the rest of the
    /// raw set is asserted by equality where it matters.
    static func isRaw(_ attributes: termios) -> Bool {
        let localMask = tcflag_t(ICANON | ECHO | ECHOE | ECHONL | ISIG | IEXTEN)
        let inputMask = tcflag_t(
            IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON | IXOFF | IMAXBEL | INPCK
        )
        let outputMask = tcflag_t(OPOST)
        let needed = tcflag_t(CREAD | CLOCAL)
        return attributes.c_lflag & localMask == 0
            && attributes.c_iflag & inputMask == 0
            && attributes.c_oflag & outputMask == 0
            && attributes.c_cflag & needed == needed
            && attributes.c_cflag & tcflag_t(CSIZE) == tcflag_t(CS8)
            && attributes.c_cflag & tcflag_t(PARENB | CSTOPB | CRTSCTS) == 0
    }
}
