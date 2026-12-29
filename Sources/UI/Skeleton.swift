import SwiftUI

/// Skeleton (骨架屏): the placeholders a page shows while its first load is
/// still in flight. Each one is laid out like the real content it stands in
/// for — same sizes and spacing — so the page does not jump when the data
/// arrives; the skeleton is simply swapped for the real rows.
///
/// Shown whenever a page has no content yet and is loading — first open and
/// pull-to-refresh alike, because reload clears the list before fetching.
/// Paging keeps the footer spinner instead: old rows stay on screen while
/// the next page loads. Search is covered too: its three kinds each have
/// their own row below; its paging footer keeps LoadingRow().

/// The skeleton fill: a muted grey that reads as a placeholder on white and
/// on every dark theme, without borrowing the accent — a placeholder is not
/// an action.
private enum SkeletonFill {
    static var color: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.20, alpha: 1)
                : UIColor(white: 0.86, alpha: 1)
        })
    }
}

/// One placeholder block: a rounded rectangle — or a circle for avatars — in
/// the skeleton fill, with a soft band sliding across it. With Reduce Motion
/// on (the system setting, or the app's own 减弱动态效果) the band stays off
/// and the block just sits there.
struct SkeletonBar: View {
    /// A fixed width, or nil to take what the parent offers.
    var width: CGFloat? = nil
    /// A fixed height, or nil to take what the parent offers.
    var height: CGFloat? = nil
    var cornerRadius: CGFloat = 4
    var circle: Bool = false

    @State private var shimmering = false

    private var reduceMotion: Bool {
        UIAccessibility.isReduceMotionEnabled || OolongMotion.reduceMotion
    }

    var body: some View {
        shape
            .fill(SkeletonFill.color)
            .frame(width: width, height: height)
            .overlay { shimmer }
            .clipShape(shape)
            .accessibilityHidden(true)
            // Placeholders leave the shared way (ContentSwap): fade out
            // while the real rows condense in on settle.
            .transition(OolongMotion.swap)
    }

    private var shape: AnyShape {
        circle
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// The band: a soft white gradient, half the block wide, sliding left to
    /// right on a loop. One band per block, so the rows shimmer on their own
    /// phase instead of in lockstep.
    @ViewBuilder
    private var shimmer: some View {
        if !reduceMotion {
            GeometryReader { geo in
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0),
                        Color.white.opacity(0.5),
                        Color.white.opacity(0)
                    ]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.5)
                .offset(x: shimmering ? geo.size.width : -geo.size.width * 0.5)
                .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: shimmering)
            }
            .onAppear { shimmering = true }
        }
    }
}

/// One feed thread row as placeholders, laid out like ExploreRow /
/// ThreadRowView: a 36pt round avatar with a name line and a time line
/// beside it, a bold title in two lines, three preview lines, a three-square
/// picture grid, and the action row (a forum chip, then three short actions).
/// The List's row insets come from the call site, the way the real rows do.
struct FeedThreadSkeleton: View {
    /// The row's own vertical padding: ExploreRow pads 8, ThreadRowView pads
    /// OolongTheme.rowPadding (4).
    var verticalPadding: CGFloat = OolongTheme.rowPadding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SkeletonBar(width: 36, height: 36, circle: true)
                VStack(alignment: .leading, spacing: 4) {
                    SkeletonBar(width: 96, height: 14)
                    SkeletonBar(width: 64, height: 12)
                }
                Spacer()
            }
            SkeletonBar(height: 16)
            SkeletonBar(width: 200, height: 16)
            SkeletonBar(height: 15)
            SkeletonBar(height: 15)
            SkeletonBar(width: 160, height: 15)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonBar(cornerRadius: OolongTheme.smallRadius)
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .padding(.top, 2)
            HStack(spacing: 18) {
                SkeletonBar(width: 64, height: 28, cornerRadius: 14)
                Spacer()
                SkeletonBar(width: 40, height: 12)
                SkeletonBar(width: 40, height: 12)
                SkeletonBar(width: 40, height: 12)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, verticalPadding)
        .accessibilityHidden(true)
    }
}

/// The forum header as placeholders, laid out like ForumHeaderView: a 64pt
/// round avatar with the name and slogan beside it, the stats row, and the
/// full-width follow/sign capsule.
struct ForumHeaderSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SkeletonBar(width: 64, height: 64, circle: true)
                VStack(alignment: .leading, spacing: 4) {
                    SkeletonBar(width: 140, height: 24)
                    SkeletonBar(width: 180, height: 13)
                }
                Spacer()
            }
            HStack(spacing: 24) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(spacing: 1) {
                        SkeletonBar(width: 48, height: 20)
                        SkeletonBar(width: 28, height: 12)
                    }
                }
                Spacer()
            }
        }
        .accessibilityHidden(true)
    }
}

/// One followed forum in the home grid as placeholders, laid out like
/// FollowedForumGridCell: a 40pt rounded-square avatar, a name line, and the
/// level pill at the end.
struct ForumGridSkeletonCell: View {
    var body: some View {
        HStack(spacing: 10) {
            SkeletonBar(width: 40, height: 40, cornerRadius: 8)
            SkeletonBar(width: 72, height: 15)
            Spacer()
            SkeletonBar(width: 54, height: 20, cornerRadius: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// One ranked row as placeholders, laid out like the hot page's topic and
/// thread rows: a rank number, then a name line and a count line.
struct HotRankSkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBar(width: 24, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                SkeletonBar(width: 160, height: 15)
                SkeletonBar(width: 80, height: 11)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

/// One ranked forum as placeholders, laid out like ExploreView's forum rank
/// row: a rank number, a 40pt rounded avatar, a name line and a detail line,
/// and the follow chip at the end.
struct ForumRankSkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBar(width: 24, height: 20)
            SkeletonBar(width: 40, height: 40, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                SkeletonBar(width: 110, height: 15)
                SkeletonBar(width: 140, height: 11)
            }
            Spacer()
            SkeletonBar(width: 56, height: 28, cornerRadius: 14)
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

/// The thread page's first load as placeholders: the opening post's text
/// lines, the three action pills, the reply header, and three reply floors.
/// The title and author above it are real — the detail page already has the
/// thread — so they are not faked here.
struct ThreadDetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The opening post's body: 17pt text lines.
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(height: 22)
                SkeletonBar(height: 22)
                SkeletonBar(height: 22)
                SkeletonBar(width: 180, height: 22)
            }
            .padding(.horizontal, OolongTheme.padding)
            .padding(.vertical, 8)
            // 点赞 / 收藏 / 分享 pills: 36pt capsules.
            HStack(spacing: 8) {
                SkeletonBar(width: 84, height: 36, cornerRadius: 18)
                SkeletonBar(width: 76, height: 36, cornerRadius: 18)
                SkeletonBar(width: 76, height: 36, cornerRadius: 18)
                Spacer()
            }
            .padding(.horizontal, OolongTheme.padding)
            .padding(.vertical, 8)
            // The reply header: "回复 N", the sort menu, and the 全部 / 只看楼主 switch.
            HStack(spacing: 12) {
                SkeletonBar(width: 90, height: 16)
                Spacer()
                SkeletonBar(width: 52, height: 14)
                SkeletonBar(width: 160, height: 28, cornerRadius: 8)
            }
            .padding(.horizontal, OolongTheme.padding)
            .padding(.vertical, 10)
            // The reply floors, laid out like PostCell.
            ForEach(0..<3, id: \.self) { _ in
                PostCellSkeleton()
            }
        }
        .accessibilityHidden(true)
    }
}

/// One reply floor as placeholders, laid out like PostCell: a 36pt round
/// avatar with a name line beside it, three text lines, and the time/action
/// row at the bottom.
struct PostCellSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SkeletonBar(width: 36, height: 36, circle: true)
                SkeletonBar(width: 100, height: 15)
                Spacer()
            }
            SkeletonBar(height: 20)
            SkeletonBar(height: 20)
            SkeletonBar(width: 200, height: 20)
            HStack(spacing: 10) {
                SkeletonBar(width: 90, height: 12)
                Spacer()
                SkeletonBar(width: 36, height: 12)
                SkeletonBar(width: 36, height: 12)
            }
        }
        .padding(OolongTheme.padding)
        .accessibilityHidden(true)
    }
}

/// The profile header as placeholders, laid out like UserProfileView's
/// header: an 80pt round avatar, a name line, two intro lines, the stats
/// row, the full-width action capsule, and the facts row. The List's row
/// insets come from the call site, the way the real header does.
struct ProfileHeaderSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SkeletonBar(width: 80, height: 80, circle: true)
            SkeletonBar(width: 160, height: 23)
            SkeletonBar(height: 15)
            SkeletonBar(width: 220, height: 15)
            HStack(spacing: 24) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(spacing: 2) {
                        SkeletonBar(width: 44, height: 20)
                        SkeletonBar(width: 28, height: 12)
                    }
                }
                Spacer()
            }
            SkeletonBar(height: 38, cornerRadius: 19)
            HStack(spacing: 14) {
                SkeletonBar(width: 120, height: 12)
                SkeletonBar(width: 80, height: 12)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One profile reply as placeholders, laid out like ProfileReplyRow: a 36pt
/// round avatar with a name line beside it, a title in two lines, and the
/// quoted reply in an inset card.
struct ProfileReplySkeletonRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SkeletonBar(width: 36, height: 36, circle: true)
                SkeletonBar(width: 96, height: 14)
                SkeletonBar(width: 64, height: 12)
                Spacer()
            }
            SkeletonBar(height: 16)
            SkeletonBar(width: 200, height: 16)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBar(height: 15)
                SkeletonBar(width: 180, height: 15)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.vertical, OolongTheme.rowPadding)
        .accessibilityHidden(true)
    }
}

/// One followed forum on a profile page as placeholders, laid out like
/// ProfileForumRow: a 48pt round avatar with a name line and a slogan line
/// beside it.
struct ProfileForumSkeletonRow: View {
    var body: some View {
        HStack(spacing: 8) {
            SkeletonBar(width: 48, height: 48, circle: true)
            VStack(alignment: .leading, spacing: 2) {
                SkeletonBar(width: 120, height: 16)
                SkeletonBar(width: 180, height: 14)
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}

/// One message as placeholders, laid out like MessageView's rows: a 36pt
/// round avatar with a name line and a time line beside it, two content
/// lines, and the thread title in an inset quote card. The 赞 tab's rows
/// show three overlapping 28pt avatars and one line instead
/// (`overlapAvatars`, no content text).
struct MessageSkeletonRow: View {
    var overlapAvatars: Bool = false
    var showsContentText: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if overlapAvatars {
                HStack(spacing: 10) {
                    HStack(spacing: -8) {
                        ForEach(0..<3, id: \.self) { _ in
                            SkeletonBar(width: 28, height: 28, circle: true)
                        }
                    }
                    SkeletonBar(width: 150, height: 14)
                    Spacer()
                }
            } else {
                HStack(spacing: 8) {
                    SkeletonBar(width: 36, height: 36, circle: true)
                    VStack(alignment: .leading, spacing: 1) {
                        SkeletonBar(width: 96, height: 14)
                        SkeletonBar(width: 64, height: 12)
                    }
                    Spacer()
                }
            }
            if showsContentText {
                SkeletonBar(height: 15)
                SkeletonBar(width: 220, height: 15)
            }
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBar(height: 14)
                SkeletonBar(width: 160, height: 14)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        }
        .padding(.vertical, 12)
        .accessibilityHidden(true)
    }
}

/// One search thread hit as placeholders, laid out like SearchView's
/// searchThreadRow: a semibold title in two lines, two content lines, a
/// three-square picture grid, and the meta row (forum chip, author, reply
/// count, time). Same approximation as the feed row: a single-image hit
/// shows one full-width picture, the skeleton draws three squares.
struct SearchThreadSkeletonRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SkeletonBar(height: 16)
            SkeletonBar(width: 200, height: 16)
            SkeletonBar(height: 15)
            SkeletonBar(width: 180, height: 15)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonBar(cornerRadius: OolongTheme.smallRadius)
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .padding(.top, 2)
            HStack(spacing: 8) {
                SkeletonBar(width: 56, height: 22, cornerRadius: 11)
                SkeletonBar(width: 48, height: 12)
                SkeletonBar(width: 40, height: 12)
                Spacer()
                SkeletonBar(width: 56, height: 12)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

/// One search forum hit as placeholders, laid out like SearchView's forum
/// row: a 44pt round avatar with a name line, a slogan line, and a follower
/// count line beside it.
struct SearchForumSkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBar(width: 44, height: 44, circle: true)
            VStack(alignment: .leading, spacing: 3) {
                SkeletonBar(width: 120, height: 15)
                SkeletonBar(width: 180, height: 12)
                SkeletonBar(width: 90, height: 12)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }
}

/// One search user hit as placeholders, laid out like SearchView's user
/// row: a 44pt round avatar with a name line and two intro lines beside it.
struct SearchUserSkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBar(width: 44, height: 44, circle: true)
            VStack(alignment: .leading, spacing: 3) {
                SkeletonBar(width: 110, height: 15)
                SkeletonBar(height: 12)
                SkeletonBar(width: 170, height: 12)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }
}
