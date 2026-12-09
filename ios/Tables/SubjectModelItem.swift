// Copyright David Sansome
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import WaniKaniAPI

class SubjectModelItem: TableModelItem {
  let subject: TKMSubject
  let readingWrong: Bool
  let meaningWrong: Bool

  weak var delegate: SubjectDelegate?
  var assignment: TKMAssignment?
  var showLevelNumber = true
  var showAnswers = true
  var gradientColors: [Any]?
  // Draw the subject in a small coloured tile on a plain card row, instead of filling the whole
  // row with the subject's colour.
  var showsTile = false

  init(subject: TKMSubject, delegate: SubjectDelegate, assignment: TKMAssignment? = nil,
       readingWrong: Bool = false, meaningWrong: Bool = false) {
    self.subject = subject
    self.delegate = delegate
    self.assignment = assignment
    self.readingWrong = readingWrong
    self.meaningWrong = meaningWrong
  }

  var cellFactory: TableModelCellFactory {
    .fromInterfaceBuilder(nibName: "SubjectModelItem")
  }
}

private let kJapaneseTextImageSize: CGFloat = 26.0
private let kFontSize: CGFloat = UIFontMetrics.default.scaledValue(for: 14.0)
// How far a subject's tile reaches past its text.
private let kTilePadding = CGSize(width: 8, height: 6)

class SubjectModelView: TableModelCell {
  @TypedModelItem var item: SubjectModelItem

  private weak var gradient: CAGradientLayer?
  private let tile = UIView()
  private let readingRow = UIStackView()
  private let readingSpacer = UIView()
  private let levelPill = PillLabel()

  @IBOutlet var levelLabel: UILabel!
  @IBOutlet var subjectLabel: UILabel!
  @IBOutlet var readingLabel: UILabel!
  @IBOutlet var meaningLabel: UILabel!
  @IBOutlet var answerStack: UIStackView!

  @IBOutlet var levelLabelWidthConstraint: NSLayoutConstraint!

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    let gradientLayer = CAGradientLayer()
    gradient = gradientLayer
    layer.insertSublayer(gradientLayer, at: 0)
    tile.layer.cornerRadius = 10
    tile.layer.cornerCurve = .continuous
  }

  override func awakeFromNib() {
    super.awakeFromNib()
    // A long meaning is truncated rather than squashing the subject, whose tile is sized from it.
    subjectLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    // The tile follows the subject's text as it changes when the cell is reused, and is at least
    // square so a single character doesn't get a narrow one.
    tile.translatesAutoresizingMaskIntoConstraints = false
    tile.isUserInteractionEnabled = false
    contentView.insertSubview(tile, at: 0)
    let tileWidth = tile.widthAnchor.constraint(equalTo: subjectLabel.widthAnchor,
                                                constant: kTilePadding.width * 2)
    tileWidth.priority = .defaultHigh
    NSLayoutConstraint.activate([
      tile.centerXAnchor.constraint(equalTo: subjectLabel.centerXAnchor),
      tile.centerYAnchor.constraint(equalTo: subjectLabel.centerYAnchor),
      tile.heightAnchor.constraint(equalTo: subjectLabel.heightAnchor,
                                   constant: kTilePadding.height * 2),
      tile.widthAnchor.constraint(greaterThanOrEqualTo: tile.heightAnchor),
      tileWidth,
    ])

    levelPill.font = UIFont
      .monospacedDigitSystemFont(ofSize: UIFontMetrics.default.scaledValue(for: 10.5),
                                 weight: .bold)
    levelPill.insets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
    levelPill.textColor = TKMStyle.Color.grey33
    levelPill.backgroundColor = .clear
    levelPill.layer.borderWidth = 1
    levelPill.setContentHuggingPriority(.required, for: .horizontal)
    levelPill.setContentCompressionResistancePriority(.required, for: .horizontal)
    levelPill.setContentHuggingPriority(.required, for: .vertical)
    levelPill.setContentCompressionResistancePriority(.required, for: .vertical)

    // Keeps the pill trailing-aligned even when readingLabel is hidden (e.g. no reading).
    readingSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
    readingSpacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
    // Truncate long readings before shrinking the level pill.
    readingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    readingRow.axis = .horizontal
    readingRow.alignment = .center
    readingRow.spacing = 6

    answerStack.removeArrangedSubview(readingLabel)
    readingRow.addArrangedSubview(readingSpacer)
    readingRow.addArrangedSubview(readingLabel)
    readingRow.addArrangedSubview(levelPill)
    answerStack.insertArrangedSubview(readingRow, at: 0)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    gradient?.frame = bounds

    // Make sure the level label is wide enough for two digits, even when the system
    // font is larger than normal.
    let minLevelLabelWidth = UIFontMetrics.default.scaledValue(for: 24.0)
    levelLabelWidthConstraint.constant = max(levelLabelWidthConstraint.constant,
                                             minLevelLabelWidth)
  }

  // MARK: - TKMModelCell

  override func update() {
    setShowAnswers(item.showAnswers, animated: false)

    levelLabel.isHidden = !item.showLevelNumber || item.showsTile
    let showLevelPill = item.showLevelNumber && item.showsTile
    levelPill.isHidden = !showLevelPill
    if item.showLevelNumber {
      levelLabel.text = "\(item.subject.level)"
      levelPill.text = "Lv \(item.subject.level)"
      levelPill.accessibilityLabel = "Level \(item.subject.level)"
    }
    answerStack.spacing = showLevelPill ? 2 : 0
    updateGradient()
    // The tile reaches past the subject, so leave room for it before the answers.
    (subjectLabel.superview as? UIStackView)?
      .setCustomSpacing(item.showsTile ? kTilePadding.width * 2 : 0, after: subjectLabel)
    // Tile rows have ink text on the card; full-colour rows have white text.
    let secondaryText = item.showsTile ? TKMStyle.Color.grey33 : .white
    levelLabel.textColor = secondaryText
    readingLabel.textColor = secondaryText
    meaningLabel.textColor = item.showsTile ? TKMStyle.Color.label : .white

    // The square-tile constraint can stretch the label wider than a single character; keep the
    // glyph centered in the tile.
    subjectLabel.textAlignment = item.showsTile ? .center : .natural
    subjectLabel.font = UIFont(name: TKMStyle.japaneseFontName, size: subjectLabel.font.pointSize)
    subjectLabel.attributedText = japaneseText(item.subject, imageSize: kJapaneseTextImageSize)

    switch item.subject.subjectType {
    case .radical:
      readingLabel.isHidden = true
      meaningLabel.text = item.subject
        .commaSeparatedMeanings(showOldMnemonic: Settings.showOldMnemonic)
    case .kanji:
      readingLabel.isHidden = false
      readingLabel.text = item.subject.commaSeparatedPrimaryReadings
      meaningLabel.text = item.subject
        .commaSeparatedMeanings(showOldMnemonic: Settings.showOldMnemonic)
    case .vocabulary:
      readingLabel.isHidden = item.subject.readings.isEmpty
      meaningLabel.isHidden = item.subject.meanings.isEmpty
      readingLabel.text = item.subject.commaSeparatedReadings
      meaningLabel.text = item.subject
        .commaSeparatedMeanings(showOldMnemonic: Settings.showOldMnemonic)
    default:
      break
    }

    readingRow.isHidden = readingLabel.isHidden && levelPill.isHidden

    readingLabel.font = item.readingWrong ? UIFont(name: TKMStyle.japaneseFontNameBold,
                                                   size: kFontSize)
      : UIFont(name: TKMStyle.japaneseFontName, size: kFontSize)
    meaningLabel.font = item.meaningWrong ? UIFont.systemFont(ofSize: kFontSize, weight: .bold)
      : UIFont.systemFont(ofSize: kFontSize)
  }

  func setShowAnswers(_ value: Bool, animated: Bool) {
    if !animated {
      answerStack.isHidden = !value
      answerStack.alpha = value ? 1.0 : 0.0
      return
    }

    // Unhide the answer frame and update its width.
    answerStack.isHidden = false
    setNeedsLayout()
    layoutIfNeeded()

    let visibleFrame = answerStack.frame
    var hiddenFrame = visibleFrame
    hiddenFrame.origin.x = frame.size.width

    answerStack.frame = value ? hiddenFrame : visibleFrame
    answerStack.alpha = value ? 0.0 : 1.0

    UIView.animate(withDuration: 0.5) {
      self.answerStack.frame = value ? visibleFrame : hiddenFrame
      self.answerStack.alpha = value ? 1.0 : 0.0
    } completion: { _ in
      self.answerStack.isHidden = !value
    }
  }

  override func didSelect() {
    item.delegate?.didTapSubject(item.subject)
  }

  // MARK: - UITraitEnvironment

  override func traitCollectionDidChange(_: UITraitCollection?) {
    if super.baseItem == nil {
      return
    }
    updateGradient()
  }

  private func updateGradient() {
    let colors = item.gradientColors ?? TKMStyle.gradient(forSubject: item.subject)
    if item.showsTile {
      gradient?.isHidden = true
      tile.isHidden = false
      tile.backgroundColor = UIColor(cgColor: colors.first as! CGColor)
      levelPill.layer.borderColor = TKMStyle.Color.grey80
        .resolvedColor(with: traitCollection).cgColor
    } else {
      gradient?.isHidden = false
      tile.isHidden = true
      gradient?.colors = colors
    }
  }
}
