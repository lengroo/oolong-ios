import SwiftUI

/// The springs every animation uses, ported from upstream's Motion (core/designsystem
/// theme/Motion.kt, design-system §7): a damping ratio and a response in seconds, as
/// SwiftUI's spring(response:dampingFraction:).
///
///   press    1.00 / 0.20s  pressing down: quick, no bounce
///   release  0.90 / 0.35s  letting go: slower than pressing
///   snap     0.82 / 0.35s  indicators, switches, segmented controls, small moves
///   glide    0.85 / 0.22s  the tab pill's indicator gliding to the new tab:
///                          quicker than snap, same feel
///   morph    0.85 / 0.40s  a control growing into a menu, panel or dialog
///   page     1.00 / 0.35s  pages sliding in and out
///   pop      0.55 / 0.35s  something turning on with a little bounce (a like's heart
///                          filling, a picture being picked); turning off uses dismiss
///   settle   1.00 / 0.40s  bottom sheets, dialogs, layout changes
///   present  0.90 / 0.30s  a dialog coming up
///   fadeIn   120ms         opacity appearing
///   fadeOut  100ms         opacity going away
///   dismiss  1.00 / 0.30s  closing and putting away
///
/// With 减弱动态效果 on, every spring is bounceless (damping clamped to 1) — upstream's
/// rule — and the pop scale is skipped, so toggles only cross-fade.
enum OolongMotion {
    /// Whether motion is reduced, from the setting.
    static var reduceMotion: Bool { SettingsStore.shared.reduceMotion }

    private static func spring(response: Double, damping: Double) -> Animation {
        .spring(response: response, dampingFraction: reduceMotion ? max(damping, 1) : damping)
    }

    /// Pressing down: quick, no bounce.
    static var press: Animation { spring(response: 0.2, damping: 1) }
    /// Letting go: slower than pressing.
    static var release: Animation { spring(response: 0.35, damping: 0.9) }
    /// Indicators, switches, segmented controls, small moves.
    static var snap: Animation { spring(response: 0.35, damping: 0.82) }
    /// The tab pill's indicator gliding to the new tab: quicker than snap.
    static var glide: Animation { spring(response: 0.22, damping: 0.85) }
    /// A control growing into a menu, panel or dialog.
    static var morph: Animation { spring(response: 0.4, damping: 0.85) }
    /// Pages sliding in and out.
    static var page: Animation { spring(response: 0.35, damping: 1) }
    /// Something turning on with a little bounce. Only for turning on; turning off uses dismiss.
    static var pop: Animation { spring(response: 0.35, damping: 0.55) }
    /// Bottom sheets, dialogs, layout changes.
    static var settle: Animation { spring(response: 0.4, damping: 1) }
    /// A dialog coming up.
    static var present: Animation { spring(response: 0.3, damping: 0.9) }
    /// Opacity appearing (120ms).
    static var fadeIn: Animation { .easeOut(duration: 0.12) }
    /// Opacity going away (100ms).
    static var fadeOut: Animation { .easeIn(duration: 0.1) }
    /// Closing and putting away.
    static var dismiss: Animation { spring(response: 0.3, damping: 1) }

    /// Content swapping in (upstream ContentSwap): the new content condenses from a
    /// little smaller while fading in, on settle; the old content fades out.
    static var swap: AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.96).combined(with: .opacity), removal: .opacity)
    }
}

/// A button that shrinks a little while pressed — upstream's PressFeedback.pressScale:
/// an icon button to about 0.9, a capsule button to 0.95, a card to 0.985. The press
/// goes in on `press`, out on `release`. Use it where `.plain` is now; it adds the
/// press feedback without changing the look at rest.
struct PressButtonStyle: ButtonStyle {
    /// How small the button goes while pressed.
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(configuration.isPressed ? OolongMotion.press : OolongMotion.release, value: configuration.isPressed)
    }
}

/// An icon with an on and an off look, such as a like's outlined and filled heart —
/// upstream's ToggleIcon. Turning on, the on icon grows in from 0.6 with a little
/// bounce (pop) over the off one; turning off, it shrinks away without one (dismiss).
/// With motion reduced the two only cross-fade. The caller's font and foreground
/// flow through to both icons.
struct ToggleIcon: View {
    let checked: Bool
    let on: String
    let off: String

    var body: some View {
        ZStack {
            Image(systemName: off)
                .opacity(checked ? 0 : 1)
            Image(systemName: on)
                .opacity(checked ? 1 : 0)
                .scaleEffect(OolongMotion.reduceMotion ? 1 : (checked ? 1 : 0.6))
        }
        .animation(checked ? OolongMotion.pop : OolongMotion.dismiss, value: checked)
    }
}

/// The shared namespace for page heroes (upstream's pageHero in
/// navigation/transition/PageOrigins.kt): an avatar in a list and the same avatar
/// in the profile it opens share one, so the avatar flies between them while the
/// page slides in around it. Set once at the root; nil in previews, where there
/// is no root to provide it.
private struct HeroNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var heroNamespace: Namespace.ID? {
        get { self[HeroNamespaceKey.self] }
        set { self[HeroNamespaceKey.self] = newValue }
    }
}

/// Upstream's pageHero as a matched-geometry effect: the avatar flies from the
/// row that opened the profile into the profile's header (and back), while the
/// page itself slides as usual. The source fades out while its profile is open,
/// so the two ends cross-fade instead of showing twice, the way upstream fades
/// one end into the other (HeroFade).
///
/// The source drops its effect once the profile has appeared (Router.heroProfileUid
/// is set from the profile's onAppear, deferred a frame so the avatar starts at
/// the row's frame and flies to the header). Without that the destination would
/// stay glued to the row's frame, because a NavigationStack keeps the page
/// underneath mounted.
struct PageHeroAvatar: ViewModifier {
    let userId: Int64
    let namespace: Namespace.ID?
    let isSource: Bool
    let heroUid: Int64?

    func body(content: Content) -> some View {
        if let namespace {
            content
                .matchedGeometryEffect(id: "profile-avatar-\(userId)", in: namespace, isSource: isSource && heroUid != userId)
                .opacity(isSource && heroUid == userId ? 0 : 1)
        } else {
            content
        }
    }
}

/// One count badge everywhere (upstream CountBadge): nothing at zero, the
/// number rolls as it changes, and it pops in / fades out as a whole.
struct CountBadge: View {
    let count: Int
    var body: some View {
        Group {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.red, in: Capsule())
                    .contentTransition(.numericText())
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(count > 0 ? OolongMotion.pop : OolongMotion.dismiss, value: count)
    }
}

/// One choice mark everywhere (upstream ChoiceMark): a ring that fills with
/// a check when chosen, on pop; clearing it uses dismiss.
struct ChoiceMark: View {
    let chosen: Bool
    var body: some View {
        ZStack {
            Circle().stroke(OolongTheme.separator, lineWidth: 1.5)
            if chosen {
                Circle().fill(OolongTheme.accentDeep)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.opacity)
            }
        }
        .frame(width: 22, height: 22)
        .animation(chosen ? OolongMotion.pop : OolongMotion.dismiss, value: chosen)
    }
}

/// Placeholder-to-content and other whole-page swaps (upstream ContentSwap):
/// the new content condenses in on settle while the old fades out, so every
/// page replaces its skeleton the same way.
struct ContentSwapModifier: ViewModifier {
    let swapped: Bool
    func body(content: Content) -> some View {
        content
            .transition(OolongMotion.swap)
            .animation(OolongMotion.settle, value: swapped)
    }
}

extension View {
    func contentSwap(_ swapped: Bool) -> some View { modifier(ContentSwapModifier(swapped: swapped)) }
}
