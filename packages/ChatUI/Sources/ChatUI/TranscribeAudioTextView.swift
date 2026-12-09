import Foundation
import TGUIKit
import TelegramMedia
import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import LocalAnimations
import InputTextView
import ChatHistoryModel

final class TranscribeServerLineRow: Control {
    let text: String
    let action: TranscribeServerAction
    let height: CGFloat
    private let textView = TextView()

    init(text: String, font: NSFont, color: NSColor, height: CGFloat, width: CGFloat, action: TranscribeServerAction, perform: @escaping (TranscribeServerAction) -> Void) {
        self.text = text
        self.action = action
        self.height = height
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let layout = TextViewLayout(.initialize(string: text, color: color, font: font), maximumNumberOfLines: 1, truncationType: .end, alwaysStaticItems: true)
        layout.measure(width: width)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        textView.update(layout)
        addSubview(textView)
        set(handler: { _ in perform(action) }, for: .Click)
    }

    required init(frame frameRect: NSRect) {
        self.text = ""
        self.action = .askServer
        self.height = frameRect.height
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func layout() {
        super.layout()
        textView.setFrameOrigin(.zero)
    }
}

public final class TranscribeAudioTextView : View {
    private let textView = FoldingTextView(frame: .zero)
    private var footerView: TextView?
    private var lottiePlayer: LottiePlayerView?
    private var transcriptData: ChatMediaVoiceLayoutParameters.TranscribeData?
    private var highlightedRange: NSRange?
    private var highlights: [CALayer] = []
    private(set) var serverRows: [TranscribeServerLineRow] = []
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }


    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: textView, frame: textView.frame.size.bounds)
        if let footerView = footerView {
            transition.updateFrame(view: footerView, frame: CGRect(origin: NSMakePoint(0, textView.frame.maxY + ChatMediaVoiceLayoutParameters.TranscribeData.footerSpacing), size: footerView.frame.size))
        }
        updateDots(size: size, transition: transition)
        updateServerRows(size: size, transition: transition)
    }

    private func updateServerRows(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let data = transcriptData, !serverRows.isEmpty else { return }
        var top = size.height - data.serverLinesHeight + ChatMediaVoiceLayoutParameters.TranscribeData.serverLinesSpacing
        for row in serverRows {
            transition.updateFrame(view: row, frame: NSRect(x: 0, y: top, width: size.width, height: row.height))
            top += row.height
        }
    }

    private func makeServerRows(data: ChatMediaVoiceLayoutParameters.TranscribeData, lineColor: NSColor, width: CGFloat, animated: Bool) {
        let old = serverRows
        serverRows = []
        old.forEach { performSubviewRemoval($0, animated: false) }
        guard data.serverLinesHeight > 0, width > 0 else { return }
        let perform = data.performServerAction
        for line in data.serverLines {
            let parts = ChatTranscribeServerLines.titleParts(line)
            serverRows.append(TranscribeServerLineRow(text: parts.main, font: line.highlighted ? .medium(13) : .normal(13), color: lineColor,
                                                      height: ChatMediaVoiceLayoutParameters.TranscribeData.serverLineHeight, width: width,
                                                      action: line.action, perform: perform))
            if let sub = parts.sub {
                serverRows.append(TranscribeServerLineRow(text: sub, font: .normal(11), color: lineColor.withAlphaComponent(0.7),
                                                          height: ChatMediaVoiceLayoutParameters.TranscribeData.serverSubLineHeight, width: width,
                                                          action: line.action, perform: perform))
            }
        }
        var top = (data.size ?? frame.size).height - data.serverLinesHeight + ChatMediaVoiceLayoutParameters.TranscribeData.serverLinesSpacing
        for row in serverRows {
            row.frame = NSRect(x: 0, y: top, width: width, height: row.height)
            top += row.height
            addSubview(row)
            if animated && old.isEmpty {
                row.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
    }

    private func updateDots(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let last = textView.textLayouts.last?.lines.last {
            if let view = lottiePlayer {
                let x: CGFloat
                if last.frame.maxX + view.frame.width > size.width {
                    x = -3
                } else {
                    x = last.frame.maxX
                }
                transition.updateFrame(view: view, frame: CGRect(origin: CGPoint(x: x, y: size.height - view.frame.height + 1), size: view.frame.size))
            }
        }
    }

    func updatePlaybackHighlight(at time: TimeInterval?) {
        let range = time.flatMap { time in
            transcriptData?.timedWords.last(where: { $0.start <= time && time < $0.end })?.range
        }
        guard highlightedRange != range else { return }
        highlightedRange = range
        highlights.forEach { $0.removeFromSuperlayer() }
        highlights.removeAll()
        guard let range, let data = transcriptData, let layout = data.text,
              range.location >= 0, range.location <= layout.attributedString.length,
              range.length > 0, range.length <= layout.attributedString.length - range.location else { return }

        for (view, blockRange) in zip(textView.textViews, layout.blockRanges) {
            guard let overlap = range.intersection(blockRange), overlap.length > 0,
                  let textLayout = view.textLayout else { continue }
            let localRange = NSRange(location: overlap.location - blockRange.location, length: overlap.length)
            let (origin, image) = textLayout.generateBlock(for: localRange, backgroundColor: data.fontColor.withAlphaComponent(0.18))
            guard let image else { continue }
            let highlight = SimpleLayer(frame: CGRect(origin: origin, size: image.backingSize))
            highlight.contents = image
            view.layer?.insertSublayer(highlight, at: 0)
            highlights.append(highlight)
        }
    }

    public func update(data: ChatMediaVoiceLayoutParameters.TranscribeData, lineColor: NSColor, animated: Bool) {
        updatePlaybackHighlight(at: nil)
        transcriptData = data
        makeServerRows(data: data, lineColor: lineColor, width: data.size?.width ?? frame.width, animated: animated)
        if let textLayout = data.text {
            textView.update(layout: textLayout, animated: animated, appendingAnimationView: data.isPending ? lottiePlayer : nil)
        }

        if let footer = data.footer {
            let current: TextView
            if let view = footerView {
                current = view
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                self.footerView = current
                addSubview(current)
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            current.update(footer)
        } else if let view = footerView {
            self.footerView = nil
            performSubviewRemoval(view, animated: animated)
        }

        let size = data.dotsSize
        if data.isPending, let dataSize = data.size {
            let current: LottiePlayerView
            if let view = lottiePlayer ?? textView.appendingAnimationView {
                current = view
            } else {
                current = LottiePlayerView()
                current.setFrameSize(size)
                self.lottiePlayer = current
                addSubview(current)

                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
                let animation = LocalAnimatedSticker.voice_dots
                if let compressed = animation.data {
                    let colors: [LottieColor] = [LottieColor(keyPath: "", color: data.fontColor)]
                    current.set(LottieAnimation(compressed: compressed, key: .init(key: .bundle("dots_\(animation.rawValue)"), size: size, colors: colors), playPolicy: .loop, colors: colors))
                }
            }
            updateDots(size: dataSize, transition: .immediate)
        } else if let view = lottiePlayer {
            self.lottiePlayer = nil
            performSubviewRemoval(view, animated: animated)
        }


    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
