import CX11
import Foundation
import SkrepkaCore

#if canImport(Glibc)
    import Glibc
#endif

extension XClipboardSession {
    /// Runs the clipboard session and reports connection failures before ending notifications.
    /// A protocol error such as a requestor window disappearing can be handled
    /// by the selection state machines, so the global protocol handler returns.
    ///
    /// - Parameters:
    ///   - commands: The source of pending selection and stop commands.
    ///   - wakeup: The pipe signalled when a command arrives.
    func run(commands: CommandQueue<LinuxSessionCommand>, wakeup: WakePipe) {
        XSetErrorHandler { _, _ in 0 }
        _ = Self.installIOErrorHandler

        defer {
            teardown()
            state.update {
                $0.isRunning = false
                $0.failure = connectionLost ? "The X server disconnected." : failure
            }
            notify.finish()
        }

        guard connect(), !connectionLost else { return }
        state.update {
            $0.isRunning = true
            $0.failure = nil
        }

        loop(commands: commands, wakeup: wakeup)
    }

    /// Opens the display, claims a window, subscribes to selection changes and
    /// asks for whatever is already on the clipboard.
    ///
    /// Each step that can fail records why in ``failure`` and returns false;
    /// `run(commands:wakeup:)` publishes that and tears down what was built.
    private func connect() -> Bool {
        guard let display = openDisplay(), selectXFixesExtension(on: display) else { return false }
        guard let atoms = makeSelectionWindow(on: display) else { return false }
        subscribeToSelectionChanges(on: display, atoms: atoms)
        guard !connectionLost else { return false }
        readInitialSelection(on: display, atoms: atoms)
        return true
    }

    /// Opens the configured display and records I/O errors on this session.
    private func openDisplay() -> OpaquePointer? {
        guard let display = XOpenDisplay(displayName) else {
            failure = "No X11 display could be opened."
            return nil
        }
        self.display = display
        XSetIOErrorExitHandler(
            display,
            { _, context in
                guard let context else { return }
                Unmanaged<XClipboardSession>.fromOpaque(context).takeUnretainedValue().connectionLost = true
            }, Unmanaged.passUnretained(self).toOpaque())
        return display
    }

    private func selectXFixesExtension(on display: OpaquePointer) -> Bool {
        var eventBase: Int32 = 0
        var errorBase: Int32 = 0
        guard XFixesQueryExtension(display, &eventBase, &errorBase) != 0 else {
            failure = "This X server has no XFIXES extension, so selection changes cannot be seen."
            return false
        }
        xfixesEventBase = eventBase
        return true
    }

    /// An unmapped 1×1 window on the root. It is never drawn; it exists to own
    /// the selection, to carry the properties replies land on, and to be the
    /// window XFIXES reports changes to.
    ///
    /// Selects property changes before any transfer, so a fast INCR owner
    /// cannot write its first chunk before this client starts listening.
    /// Returns the selection atoms for this display, or nil on failure.
    private func makeSelectionWindow(on display: OpaquePointer) -> XAtoms? {
        let atoms = XAtoms(display: display)
        guard !connectionLost else { return nil }
        self.atoms = atoms

        window = XCreateSimpleWindow(display, XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
        guard window != 0 else {
            failure = "The X server refused Skrepka a window."
            return nil
        }
        XSelectInput(display, window, PropertyChangeMask)

        guard seedServerTime() else {
            failure = "The X server did not provide a clipboard timestamp."
            return nil
        }
        return atoms
    }

    /// All three subtypes. `SetSelectionOwnerNotify` is the copy; the other two
    /// are the owner going away, which leaves the clipboard unowned and is
    /// worth knowing about.
    private func subscribeToSelectionChanges(on display: OpaquePointer, atoms: XAtoms) {
        let subtypes = UInt(
            XFixesSetSelectionOwnerNotifyMask
                | XFixesSelectionWindowDestroyNotifyMask
                | XFixesSelectionClientCloseNotifyMask
        )
        XFixesSelectSelectionInput(display, window, atoms.clipboard, subtypes)
        XFlush(display)
    }

    /// Reads a server timestamp from a provoked event and reports whether it arrived.
    ///
    /// ICCCM forbids `CurrentTime` in `ConvertSelection` and wants a real one
    /// for `SetSelectionOwner`. A zero-length append to a property of our own
    /// window generates a `PropertyNotify` carrying the server's clock, which
    /// is the standard way to obtain one without waiting for the user to do
    /// something. Safe to block on here and nowhere else: it runs at connect,
    /// before any transfer exists whose `PropertyNotify` this could swallow.
    private func seedServerTime() -> Bool {
        guard let display, let atoms else { return false }
        XChangeProperty(display, window, atoms.timeProperty, XA_STRING, 8, PropModeAppend, nil, 0)
        var event = XEvent()
        XSync(display, 0)
        guard !connectionLost, XCheckWindowEvent(display, window, PropertyChangeMask, &event) != 0 else {
            return false
        }
        note(time: event.xproperty.time)
        XDeleteProperty(display, window, atoms.timeProperty)
        return !connectionLost
    }

    /// Runs commands and drains queued X events before polling.
    ///
    /// `XNextEvent` can block, so call it only with an event already queued.
    /// Both command processing and event dispatch can enqueue X requests,
    /// so both flush before waiting on the display fd and the wakeup pipe.
    /// A flush can itself read events off the socket into Xlib's queue, where
    /// `poll` cannot see them, so the queue is checked again before waiting.
    ///
    /// - Parameters:
    ///   - commands: The queue drained before each wait.
    ///   - wakeup: The pipe that wakes a blocked wait when a command arrives.
    private func loop(commands: CommandQueue<LinuxSessionCommand>, wakeup: WakePipe) {
        guard let display else { return }
        let connection = XConnectionNumber(display)

        while !shouldStop, !connectionLost {
            process(commands: commands.drain())
            guard !shouldStop, !connectionLost else { break }

            XFlush(display)
            while !connectionLost, XEventsQueued(display, QueuedAlready) > 0 {
                var event = XEvent()
                XNextEvent(display, &event)
                dispatch(event)
            }
            guard !connectionLost else { break }
            XFlush(display)
            if !connectionLost, XEventsQueued(display, QueuedAlready) > 0 { continue }
            guard !connectionLost, waitForEvents(display, connection: connection, wakeup: wakeup) else {
                break
            }

            expireOverdueRead()
            expireOverdueSends()
        }
    }

    /// Waits on the server and command pipe, queuing events or recording a
    /// connection failure. Returns false when the loop should end.
    ///
    /// - Parameters:
    ///   - display: Display that receives any queued X events.
    ///   - connection: The display's socket descriptor.
    ///   - wakeup: The command pipe monitored alongside the socket.
    private func waitForEvents(_ display: OpaquePointer, connection: Int32, wakeup: WakePipe) -> Bool {
        var descriptors = [
            pollfd(fd: connection, events: Int16(POLLIN), revents: 0),
            pollfd(fd: wakeup.readEnd, events: Int16(POLLIN), revents: 0),
        ]
        let timeout: Int32 = (phase == .idle && incomingTransfers.isEmpty) ? -1 : 100
        if poll(&descriptors, nfds_t(descriptors.count), timeout) < 0 {
            if errno == EINTR { return true }
            failure = "The X11 connection failed: \(String(cString: strerror(errno)))."
            return false
        }
        if descriptors[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
            connectionLost = true
            return false
        }
        if descriptors[1].revents & Int16(POLLIN) != 0 { wakeup.drain() }
        if descriptors[0].revents & Int16(POLLIN) != 0 {
            _ = XEventsQueued(display, QueuedAfterReading)
        }
        return !connectionLost
    }

    private func dispatch(_ event: XEvent) {
        guard let atoms else { return }

        // XFIXES was assigned one base event number and defines two events, so
        // a selection change arrives as exactly the base.
        if event.type == xfixesEventBase {
            handleSelectionOwnerChange(event)
            return
        }

        switch event.type {
        case SelectionNotify:
            handle(selectionNotify: event.xselection)
        case SelectionRequest:
            handle(selectionRequest: event.xselectionrequest)
        case SelectionClear:
            note(time: event.xselectionclear.time)
            handleSelectionClear()
        case PropertyNotify:
            if event.xproperty.window == window, event.xproperty.atom == atoms.transferProperty {
                handle(propertyNotify: event.xproperty)
            } else {
                advanceIncrementalSend(for: event.xproperty)
            }
            note(time: event.xproperty.time)
        default:
            break
        }
    }

    /// A selection change, from XFIXES.
    ///
    /// Skrepka's own writes come back as these too. Their bytes are here
    /// already, so ``publishOwnSelection()`` decides what the echo means.
    /// Their reports abandon any older capture first, so a late reply or its
    /// deadline cannot publish the clipboard that the own write replaced.
    /// Foreign nonempty selections record their detection date before reading bytes;
    /// completion of an older read must not invalidate a newer history pick.
    /// Clears still abandon the read and publish an empty clipboard, but leave
    /// that date alone: an owner quitting is not a new copy.
    ///
    /// - Parameter event: The XFIXES selection notification.
    private func handleSelectionOwnerChange(_ event: XEvent) {
        let notification = withUnsafePointer(to: event) {
            $0.withMemoryRebound(to: XFixesSelectionNotifyEvent.self, capacity: 1) { $0.pointee }
        }
        guard let atoms, notification.selection == atoms.clipboard else { return }
        note(time: notification.timestamp)

        guard notification.owner != window else {
            abandonRead()
            publishOwnSelection()
            return
        }

        guard notification.owner != X11.none else {
            abandonRead()
            publish(
                .contents(PasteboardSnapshot(representations: [:], declaredTypes: [], capturedAt: Date())))
            return
        }
        let detectedAt = Date()
        state.update { $0.lastForeignCopyAt = detectedAt }
        beginRead(at: notification.timestamp, detectedAt: detectedAt)
    }

    /// Runs queued commands until the display is lost or the batch is exhausted.
    private func process(commands: [LinuxSessionCommand]) {
        for command in commands {
            guard !connectionLost else { break }
            switch command {
            case .stop: shouldStop = true
            case .setSelection(let payload, let write): takeSelection(payload, as: write)
            }
        }
    }

    /// Releases the capture state and closes the display on its owning thread.
    private func teardown() {
        abandonRead()
        guard let display else { return }
        if !connectionLost {
            cancelIncrementalSends()
            if let atoms, ownedSince != 0 {
                XSetSelectionOwner(display, atoms.clipboard, X11.none, lastServerTime)
            }
            if window != 0 { XDestroyWindow(display, window) }
        }
        window = 0
        XCloseDisplay(display)
        self.display = nil
    }
}
