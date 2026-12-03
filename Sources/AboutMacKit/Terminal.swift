import Darwin
import Foundation

// Shared terminal layer: raw input, restore bytes, SIGTERM/SIGHUP restore, SIGWINCH self-pipe,
// synchronized frame writer, key/resize polling. The signal handlers use only write, tcsetattr and _exit,
// and read plain pointers that are set before the handlers are installed (never a Swift array or class).

nonisolated(unsafe) private var restoreBuf: UnsafeMutablePointer<UInt8>? = nil
nonisolated(unsafe) private var restoreLen = 0
nonisolated(unsafe) private var savedTermios: UnsafeMutablePointer<termios>? = nil
nonisolated(unsafe) private var winchRead: Int32 = -1
nonisolated(unsafe) private var winchWrite: Int32 = -1

/// Bytes written on every exit path (also by the signal handler). The old buffer is leaked on purpose:
/// it is a few bytes, and a handler may still be reading it.
public func setRestoreBytes(_ s: String) {
    let b = Array(s.utf8)
    let p = UnsafeMutablePointer<UInt8>.allocate(capacity: max(1, b.count))
    p.update(from: b, count: b.count)
    restoreBuf = p
    restoreLen = b.count
}

/// Async-signal-safe: write the restore bytes and put the saved termios back.
private func restoreTerminal() {
    if let p = restoreBuf {
        var off = 0
        while off < restoreLen {
            let n = write(STDOUT_FILENO, p + off, restoreLen - off)
            if n <= 0 { break }
            off += n
        }
    }
    if let t = savedTermios { tcsetattr(STDIN_FILENO, TCSANOW, t) }
}

/// Sets the restore bytes, puts a TTY stdin in non-canonical mode (no ECHO, ICANON, ISIG; VMIN 0, VTIME 0)
/// and installs the SIGTERM, SIGHUP and SIGWINCH handlers.
public func enterTerminal(restore: String = "\u{1b}[?25h") {
    setRestoreBytes(restore)
    if isatty(STDIN_FILENO) != 0 {
        let p = UnsafeMutablePointer<termios>.allocate(capacity: 1)
        if tcgetattr(STDIN_FILENO, p) == 0 {
            savedTermios = p
            var raw = p.pointee
            raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG)
            withUnsafeMutableBytes(of: &raw.c_cc) { $0[Int(VMIN)] = 0; $0[Int(VTIME)] = 0 }
            tcsetattr(STDIN_FILENO, TCSANOW, &raw)
        } else {
            p.deallocate()
        }
    }
    var fds: [Int32] = [-1, -1]
    if pipe(&fds) == 0 {
        for fd in fds { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
        winchRead = fds[0]
        winchWrite = fds[1]
        signal(SIGWINCH) { _ in
            let e = errno
            var b: UInt8 = 1
            _ = write(winchWrite, &b, 1)
            errno = e
        }
    }
    let die: @convention(c) (Int32) -> Void = { sig in restoreTerminal(); _exit(128 + sig) }
    signal(SIGTERM, die)
    signal(SIGHUP, die)
}

public func leaveTerminal() { restoreTerminal() }

public func writeOut(_ s: String) {
    let b = Array(s.utf8)
    var off = 0
    while off < b.count {
        let n = b[off...].withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
        if n <= 0 { if errno == EINTR || errno == EAGAIN { continue }; break }
        off += n
    }
}

/// One frame inside synchronized output, in a single write.
public func writeFrame(_ s: String) { writeOut("\u{1b}[?2026h" + s + "\u{1b}[?2026l") }

public struct TermEvent: Sendable {
    public var keys: [UInt8] = []
    public var resized = false
}

/// Waits up to `timeout` seconds for a key on stdin (a TTY) or a SIGWINCH.
public func pollEvent(timeout: Double) -> TermEvent {
    var fds: [pollfd] = []
    let tty = isatty(STDIN_FILENO) != 0
    if tty { fds.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)) }
    if winchRead >= 0 { fds.append(pollfd(fd: winchRead, events: Int16(POLLIN), revents: 0)) }
    var ev = TermEvent()
    let ms = Int32(max(0, (timeout * 1000).rounded(.up)))
    if fds.isEmpty { usleep(UInt32(ms) * 1000); return ev }
    guard poll(&fds, nfds_t(fds.count), ms) > 0 else { return ev }
    for f in fds where f.revents & Int16(POLLIN) != 0 {
        var buf = [UInt8](repeating: 0, count: 64)
        let n = read(f.fd, &buf, buf.count)
        if n > 0 {
            // Ctrl-D: script(1) sends it at EOF of its stdin, so it is not a key
            if f.fd == winchRead { ev.resized = true } else { ev.keys += buf[0..<n].filter { $0 != 4 } }
        }
    }
    return ev
}

public func terminalSize() -> (cols: Int, rows: Int) {
    var ws = winsize()
    return ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &ws) == 0 ? (Int(ws.ws_col), Int(ws.ws_row)) : (0, 0)
}

public func monotonicSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
