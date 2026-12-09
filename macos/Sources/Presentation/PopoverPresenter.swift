import Foundation

/// Snapshot → V2 popover model. Pure, no state, no side effects.
///
/// Rules encoded here (see docs/MACOS_UI_REBUILD.md):
/// - The headphones are the header; there is no title band.
/// - A message owns the primary action, so the action bar disappears when one is shown.
/// - Peers are targets, never rows. The route holder's target is the only active one.
public enum PopoverPresenter {
    public static func make(_ snapshot: AppSnapshot, now: Date = Date()) -> PopoverModel {
        let state = snapshot.state
        let targets = makeTargets(snapshot, state: state, now: now)

        return PopoverModel(
            state: state,
            hero: makeHero(snapshot, state: state),
            isPaused: state == .disabled,
            coach: state == .noHeadphones ? .standard : nil,
            action: makeAction(snapshot, state: state),
            quiet: state == .noPeers ? Copy.noPeersQuiet : nil,
            targetsTitle: targets.isEmpty ? nil : Copy.moveToTitle,
            targets: targets,
            message: makeMessage(snapshot)
        )
    }

    // MARK: - Hero

    private static func makeHero(_ snapshot: AppSnapshot, state: AppState) -> HeroModel? {
        guard state != .noHeadphones else { return nil }

        let name = heroName(snapshot)

        if state == .transferring, let transfer = snapshot.transfer {
            let meta: String
            switch transfer.target {
            case .local: meta = Copy.bringingHere
            case .peer(_, let peerName): meta = Copy.handingOff(to: peerName)
            }
            return HeroModel(name: name, metaText: meta, tone: .orange, symbolName: "arrow.triangle.swap")
        }

        let app = snapshot.route?.mediaApp

        switch state {
        case .disabled:
            let meta = snapshot.route == nil
                ? Copy.notConnected
                : Copy.connectedHere + Copy.appSuffix(app)
            return HeroModel(
                name: name,
                metaText: meta,
                tone: .muted,
                symbolName: "pause.circle"
            )

        case .noPeers, .idle:
            if let output = unroutedOutput(snapshot) {
                return HeroModel(name: name, metaText: Copy.audioOn(output), tone: .muted)
            }
            return HeroModel(name: name, metaText: Copy.notConnected, tone: .muted)

        case .localHoldingPlaying:
            return HeroModel(
                name: name,
                metaText: Copy.playingHere + Copy.appSuffix(app),
                tone: .green,
                showsPlayingDot: true
            )

        case .localHoldingIdle:
            return HeroModel(name: name, metaText: Copy.connectedHere, tone: .green)

        case .peerHolding:
            let peer = snapshot.route?.owner.peerName ?? "another device"
            return HeroModel(
                name: name,
                metaText: Copy.onPeer(peer) + Copy.appSuffix(app),
                tone: .blue
            )

        case .attention:
            if let output = unroutedOutput(snapshot) {
                return HeroModel(name: name, metaText: Copy.audioOn(output), tone: .orange)
            }
            let peer = snapshot.route?.owner.peerName
            let meta: String
            if let peer {
                meta = Copy.onPeer(peer) + Copy.appSuffix(app)
            } else {
                meta = snapshot.route == nil ? Copy.notConnected : Copy.connectedHere + Copy.appSuffix(app)
            }
            return HeroModel(name: name, metaText: meta, tone: .orange, symbolName: "headphones")

        case .error:
            let meta = snapshot.route == nil
                ? Copy.notConnected
                : Copy.connectedHere + Copy.appSuffix(app)
            return HeroModel(
                name: name,
                metaText: meta,
                tone: .red,
                symbolName: "headphones.slash"
            )

        case .transferring, .noHeadphones:
            return nil
        }
    }

    private static func heroName(_ snapshot: AppSnapshot) -> String {
        if let connected = snapshot.managedHeadphones.first(where: { $0.isConnected }) {
            return connected.name
        }
        if let route = snapshot.route { return route.headphoneName }
        if let first = snapshot.managedHeadphones.first { return first.name }
        return Copy.genericHeadphone
    }

    // MARK: - One action

    private static func makeAction(_ snapshot: AppSnapshot, state: AppState) -> PopoverActionModel? {
        switch state {
        case .disabled, .attention, .error, .noHeadphones:
            return nil
        case .noPeers:
            if unroutedOutput(snapshot) != nil {
                return PopoverActionModel(title: Copy.useHeadphones, kind: .primary, id: .connectHere)
            }
            return PopoverActionModel(title: Copy.connectHere, kind: .primary, id: .connectHere)
        case .idle:
            if unroutedOutput(snapshot) != nil {
                return PopoverActionModel(title: Copy.useHeadphones, kind: .primary, id: .connectHere)
            }
            return PopoverActionModel(title: Copy.bringHere, kind: .primary, id: .bringHere)
        case .peerHolding:
            return PopoverActionModel(title: Copy.bringHere, kind: .primary, id: .bringHere)
        case .localHoldingPlaying, .localHoldingIdle:
            return PopoverActionModel(title: Copy.release, kind: .secondary, id: .release)
        case .transferring:
            return PopoverActionModel(title: Copy.cancel, kind: .secondary, id: .cancel, isBusy: true)
        }
    }

    /// Headphones are linked over Bluetooth but macOS is playing through another output.
    /// Bluetooth connectivity alone must never be presented as the route.
    private static func unroutedOutput(_ snapshot: AppSnapshot) -> String? {
        guard snapshot.route == nil,
              snapshot.managedHeadphones.contains(where: { $0.isConnected }),
              let output = snapshot.audioOutputName else { return nil }
        return output
    }

    // MARK: - Targets

    private static func makeTargets(_ snapshot: AppSnapshot, state: AppState, now: Date) -> [TargetModel] {
        // With no object there is nothing to move, so there are no destinations.
        guard state != .noHeadphones else { return [] }

        // Equal-rank peers keep a fixed order by id. Sorting by lastSeen swapped
        // tiles on every heartbeat, since each peer's packet made it "newest".
        let peers = snapshot.peerDevices.sorted { left, right in
            let leftRank = targetRank(left, snapshot: snapshot)
            let rightRank = targetRank(right, snapshot: snapshot)
            if leftRank != rightRank { return leftRank < rightRank }
            return left.id < right.id
        }

        // While a transfer runs, or when the route is broken, every target is inert.
        let locked = state == .transferring || state == .error || state == .disabled

        return peers.map { peer in
            let active = snapshot.isRouteOwner(peer)
            let stale = snapshot.isStale(peer, now: now)
            return TargetModel(
                id: peer.id,
                name: peer.name,
                symbolName: peer.iconName,
                isActive: active,
                isPlaying: peer.playback == .playing,
                isDisabled: locked || active || stale,
                isDimmed: locked || stale,
                isStale: stale,
                accessibilityLabel: Copy.targetAccessibility(name: peer.name, isActive: active)
            )
        }
    }

    /// Holder first, then playing, then idle, then stale.
    private static func targetRank(_ device: DeviceSnapshot, snapshot: AppSnapshot) -> Int {
        if snapshot.isRouteOwner(device) { return 0 }
        if device.playback == .playing { return 1 }
        return 2
    }

    // MARK: - Message

    private static func makeMessage(_ snapshot: AppSnapshot) -> MessageModel? {
        guard let notice = snapshot.notice else { return nil }

        switch notice {
        case .busy(let holder):
            return MessageModel(
                kind: .attention,
                title: Copy.busyTitle(holder),
                body: Copy.busyBody,
                primaryTitle: Copy.tryAgain,
                primaryAction: .retryTransfer
            )
        case .permission:
            return MessageModel(
                kind: .attention,
                title: Copy.permissionTitle,
                body: Copy.permissionBody,
                primaryTitle: Copy.openBluetoothSettings,
                primaryAction: .openBluetoothSettings
            )
        case .timeout(let holder):
            return MessageModel(
                kind: .attention,
                title: holder.map { "No response from \($0)" } ?? Copy.timeoutTitle,
                body: Copy.timeoutBody,
                primaryTitle: Copy.tryAgain,
                primaryAction: .retryTransfer
            )
        case .noAudioOutput(let device):
            return MessageModel(
                kind: .attention,
                title: Copy.noOutputTitle(device),
                body: Copy.noOutputBody,
                primaryTitle: Copy.reconnect,
                primaryAction: .reconnectHeadphones,
                secondaryTitle: Copy.openSoundSettings,
                secondaryAction: .openSoundSettings
            )
        case .failure(let reason):
            // Never print the title twice: a bare reason equal to the headline falls back
            // to the recovery guidance.
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = trimmed.isEmpty || trimmed.lowercased() == Copy.failureTitle.lowercased()
                ? Copy.failureBody
                : trimmed
            return MessageModel(
                kind: .failure,
                title: Copy.failureTitle,
                body: body,
                primaryTitle: Copy.openBluetoothSettings,
                primaryAction: .openBluetoothSettings
            )
        }
    }
}
