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
import GameController
import WaniKaniAPI

private let kDefaultAnimationDuration: TimeInterval = 0.25
// Undocumented, but it's what the keyboard animations use.
private let kDefaultAnimationCurve = UIView.AnimationCurve(rawValue: 7)!

// The previous subject shrinks into a pill like the Level and SRS stage chips, in its type's
// colour.
private let kPreviousSubjectFontSize: CGFloat = 14
private let kPreviousSubjectHorizontalPadding: CGFloat = 12
private let kPreviousSubjectVerticalPadding: CGFloat = 4
private let kPreviousSubjectAnimationDuration: Double = 0.3
private let kPreviousSubjectArrowSpacing: CGFloat = 5

// Text on the reading strip (paper on ink, or ink on paper in dark mode), and on the meaning strip.
private let kReadingTextColor = TKMStyle.readingTextColor
private let kMeaningTextColor = TKMStyle.Color.label
private let kDefaultButtonTintColor = UIButton().tintColor

// If the keyboard height changes by less than this amount, the question label will stay where it
// is.
private let kSmallKeyboardHeightChange: CGFloat = 50.0
private let kChipsBottomMargin: CGFloat = 24.0

enum AnswerResult {
  case Correct
  case Incorrect
  case OverrideAnswerCorrect
  case AskAgainLater
  case Exclude

  var correct: Bool {
    self == .Correct || self == .OverrideAnswerCorrect
  }
}

private func copyLabel(_ original: UILabel) -> UILabel {
  let copy = UILabel()
  copy.isHidden = original.isHidden
  copy.transform = original.transform
  copy.bounds = original.bounds
  copy.center = original.center
  copy.attributedText = original.attributedText
  copy.font = original.font
  copy.textColor = original.textColor
  copy.textAlignment = original.textAlignment
  original.superview?.addSubview(copy)
  return copy
}

private let kDotColorApprentice = TKMStyle.color(forSRSStageCategory: .apprentice)
private let kDotColorGuru = TKMStyle.color(forSRSStageCategory: .guru)
private let kDotColorMaster = TKMStyle.color(forSRSStageCategory: .master)
private let kDotColorEnlightened = TKMStyle.color(forSRSStageCategory: .enlightened)
private let kDotColorBurned = TKMStyle.color(forSRSStageCategory: .burned)

private func getDots(stage: SRSStage) -> NSAttributedString? {
  var string: NSMutableAttributedString?
  switch stage {
  case .apprentice1:
    string = NSMutableAttributedString(string: "•◦◦◦",
                                       attributes: [.foregroundColor: kDotColorApprentice])
  case .apprentice2:
    string = NSMutableAttributedString(string: "••◦◦",
                                       attributes: [.foregroundColor: kDotColorApprentice])
  case .apprentice3:
    string = NSMutableAttributedString(string: "•••◦",
                                       attributes: [.foregroundColor: kDotColorApprentice])
  case .apprentice4:
    string = NSMutableAttributedString(string: "••••◦",
                                       attributes: [.foregroundColor: kDotColorApprentice])
    string?
      .addAttribute(.foregroundColor, value: kDotColorGuru, range: NSRange(location: 4, length: 1))
  case .guru1:
    string = NSMutableAttributedString(string: "•◦", attributes: [.foregroundColor: kDotColorGuru])
  case .guru2:
    string = NSMutableAttributedString(string: "••◦", attributes: [.foregroundColor: kDotColorGuru])
    string?
      .addAttribute(.foregroundColor, value: kDotColorMaster,
                    range: NSRange(location: 2, length: 1))
  case .master:
    string = NSMutableAttributedString(string: "•◦",
                                       attributes: [.foregroundColor: kDotColorMaster])
    string?
      .addAttribute(.foregroundColor, value: kDotColorEnlightened,
                    range: NSRange(location: 1, length: 1))
  case .enlightened:
    string = NSMutableAttributedString(string: "•◦",
                                       attributes: [.foregroundColor: kDotColorEnlightened])
    string?
      .addAttribute(.foregroundColor, value: kDotColorBurned,
                    range: NSRange(location: 1, length: 1))
  case .burned:
    string = NSMutableAttributedString(string: "•", attributes: [.foregroundColor: kDotColorBurned])
  default:
    string = nil
  }
  return string
}

private class AnimationContext {
  let cheats: Bool
  let subjectDetailsViewShown: Bool

  private var fadingLabels = [(UILabel, UILabel)]()

  init(cheats: Bool, subjectDetailsViewShown: Bool) {
    self.cheats = cheats
    self.subjectDetailsViewShown = subjectDetailsViewShown
  }

  func addFadingLabel(original: UILabel) {
    let copy = copyLabel(original)
    original.alpha = 0.0
    fadingLabels.append((original, copy))
  }

  // Call inside the animation block, after laying out the new positions. Each copy is pinned to its
  // original with constraints rather than moved to where the original is now, so it keeps following
  // the original if the original moves again during the animation (the keyboard appearing moves
  // the question label after this is called).
  func animateFadingLabels() {
    guard let superview = fadingLabels.first?.0.superview else { return }
    for (original, copy) in fadingLabels {
      original.alpha = 1.0
      copy.translatesAutoresizingMaskIntoConstraints = false
      switch original.textAlignment {
      case NSTextAlignment.natural, NSTextAlignment.left:
        NSLayoutConstraint.activate([
          copy.leadingAnchor.constraint(equalTo: original.leadingAnchor),
          copy.topAnchor.constraint(equalTo: original.topAnchor),
        ])
      default:
        NSLayoutConstraint.activate([
          copy.centerXAnchor.constraint(equalTo: original.centerXAnchor),
          copy.centerYAnchor.constraint(equalTo: original.centerYAnchor),
          copy.widthAnchor.constraint(equalTo: original.widthAnchor),
          copy.heightAnchor.constraint(equalTo: original.heightAnchor),
        ])
      }
      copy.transform = original.transform
      copy.alpha = 0.0
    }
    superview.layoutIfNeeded()
  }

  deinit {
    for (_, copy) in fadingLabels {
      copy.removeFromSuperview()
    }
  }
}

@objc
protocol ReviewViewControllerDelegate: AnyObject {
  func allowsCheats(forReviewItem item: ReviewItem) -> Bool
  func allowsCustomFonts() -> Bool
  func showsSuccessRate() -> Bool
  func finishedAllReviewItems(_ reviewViewController: ReviewViewController)

  // Only real review sessions show a Live Activity, not lessons.
  @objc optional func showsLiveActivity() -> Bool

  @objc optional func tappedMenuButton(reviewViewController: ReviewViewController,
                                       menuButton: UIButton)
  @objc optional func tappedCloseButton(reviewViewController: ReviewViewController,
                                        closeButton: UIButton)
}

class ReviewViewController: UIViewController, UITextFieldDelegate, SubjectDelegate {
  private var kanaInput: TKMKanaInput!
  private let hapticGenerator = UIImpactFeedbackGenerator(style: UIImpactFeedbackGenerator
    .FeedbackStyle.light)
  private let tickImage = UIImage(systemName: "checkmark.circle")!
  private let forwardArrowImage = Asset.icArrowForwardWhite.image
  private let skipImage = UIImage(systemName: "goforward.plus")!

  private var services: TKMServices!
  private var showMenuButton: Bool!
  private var showSubjectHistory: Bool!
  private weak var delegate: ReviewViewControllerDelegate!

  private var session: ReviewSession!

  private var lastMarkAnswerWasFirstTime = false
  private var ankiModeCachedSubmit = false
  private var isAnimatingSubjectDetailsView = false
  private var gamepadCheatsheetAnswersRevealedOverride: Bool?
  private var gameControllers: [GCController] = []
  private var gamepadButtonStates: [ObjectIdentifier: Set<String>] = [:]
  private let gamepadCheatsheetView = GamepadCheatsheetView()

  private var isShowingWrongAnswer = false

  private let previousSubjectArrow = UIImageView()

  private var previousSubject: TKMSubject?
  private var previousSubjectLabel: UILabel?

  private var isPracticeSession = false
  private let liveActivitySessionID = UUID()

  private var isAnkiModeActiveForCurrentTask: Bool {
    guard Settings.ankiMode, session != nil, session.activeTaskType != nil else { return false }
    switch Settings.ankiModeTaskType {
    case .both: return true
    case .readingOnly: return session.activeTaskType == .reading
    case .meaningOnly: return session.activeTaskType == .meaning
    }
  }

  // These are set to match the keyboard animation.
  private var animationDuration: Double = kDefaultAnimationDuration
  private var animationCurve: UIView.AnimationCurve = kDefaultAnimationCurve
  private var previousKeyboardInsetHeight: CGFloat?
  // The keyboard's inset height the last time it was shown.  Unlike previousKeyboardInsetHeight
  // this isn't cleared when the keyboard hides, so we can put the answer field back in the right
  // place before the keyboard reappears.
  private var lastShownKeyboardInsetHeight: CGFloat?

  private var currentFontName: String!
  private var availableFonts: [String]?
  private var defaultFontSize: Double!

  @IBOutlet private var menuButton: UIButton!

  // The header over the subject: close, progress, quick settings.
  private let closeButton = UIButton(type: .system)
  private let settingsButton = UIButton(type: .system)
  private let headerProgressLabel = UILabel()
  private let headerAccuracyLabel = UILabel()
  private let headerTrack = UIView()
  private let headerFill = UIView()
  private var headerFillWidth: NSLayoutConstraint!
  // Level and SRS stage chips at the bottom of the subject.
  private let levelChip = PillLabel()
  private let srsChip = PillLabel()
  private let chips = UIStackView()
  // How far the subject's bottom edge is lifted so it's centred in the space above the chips,
  // rather than over them. Zero when there are no chips or the subject details are shown.
  private var chipsInset: CGFloat = 0
  // How far the subject is nudged to stay put when the keyboard changes size slightly.
  private var keyboardNudge: CGFloat = 0
  private let waves = WavesView()
  @IBOutlet private var questionBackground: GradientView!
  @IBOutlet private var promptBackground: GradientView!
  @IBOutlet private var questionLabel: UILabel!
  @IBOutlet private var promptLabel: UILabel!
  @IBOutlet private var answerField: AnswerTextField!
  @IBOutlet private var submitButton: UIButton!
  @IBOutlet private var addSynonymButton: UIButton!
  @IBOutlet private var revealAnswerButton: UIButton!
  @IBOutlet private var progressBar: UIProgressView!
  @IBOutlet private var subjectDetailsView: SubjectDetailsView!
  @IBOutlet private var previousSubjectButton: UIButton!

  @IBOutlet private var wrapUpLabel: UILabel!
  @IBOutlet private var successRateLabel: UILabel!
  @IBOutlet private var doneLabel: UILabel!
  @IBOutlet private var queueLabel: UILabel!
  @IBOutlet private var wrapUpIcon: UIImageView!
  @IBOutlet private var successRateIcon: UIImageView!
  @IBOutlet private var doneIcon: UIImageView!
  @IBOutlet private var queueIcon: UIImageView!
  @IBOutlet private var levelLabel: UILabel!

  @IBOutlet private var answerFieldToBottomConstraint: NSLayoutConstraint!
  @IBOutlet private var answerFieldToSubjectDetailsViewConstraint: NSLayoutConstraint!
  @IBOutlet private var previousSubjectButtonWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var previousSubjectButtonHeightConstraint: NSLayoutConstraint!
  @IBOutlet private var questionLabelBottomConstraint: NSLayoutConstraint!

  @IBOutlet private var successRateIconWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var doneIconWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var queueIconWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var wrapUpIconWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var promptLabelHeightConstraint: NSLayoutConstraint!
  @IBOutlet private var answerFieldHeightConstraint: NSLayoutConstraint!

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    kanaInput = TKMKanaInput(delegate: self)
  }

  public func setup(services: TKMServices,
                    items: [ReviewItem],
                    showMenuButton: Bool,
                    showSubjectHistory: Bool,
                    delegate: ReviewViewControllerDelegate,
                    isPracticeSession: Bool = false) {
    self.services = services
    self.showMenuButton = showMenuButton
    self.showSubjectHistory = showSubjectHistory
    self.delegate = delegate
    self.isPracticeSession = isPracticeSession

    session = ReviewSession(services: services, items: items,
                            isPracticeSession: isPracticeSession)
  }

  public var activeQueueLength: Int {
    session.activeQueueLength
  }

  public var canWrapUp: Bool {
    session.canWrapUp
  }

  public var tasksAnsweredCorrectly: Int {
    session.tasksAnsweredCorrectly
  }

  // MARK: - UIViewController

  private let nd = NotificationDispatcher()

  override func viewDidLoad() {
    super.viewDidLoad()

    TKMStyle.addShadowToView(questionLabel, offset: 1, opacity: 0.2, radius: 4)

    // The subject sits on a block of its colour with rounded bottom corners and a faint wave
    // pattern, above paper.
    view.backgroundColor = TKMStyle.Color.background
    questionBackground.layer.cornerRadius = 28
    questionBackground.layer.cornerCurve = .continuous
    questionBackground.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    questionBackground.clipsToBounds = true
    waves.waveColor = UIColor.white.withAlphaComponent(0.08)
    // A faint dark fill between the lines, like the mocks.
    waves.fillColor = UIColor.black.withAlphaComponent(0.08)
    waves.radius = 36
    waves.translatesAutoresizingMaskIntoConstraints = false
    waves.isHidden = !Settings.showWavesBackground
    questionBackground.insertSubview(waves, at: 0)

    setUpHeader()
    setUpChips()
    NSLayoutConstraint.activate([
      waves.leadingAnchor.constraint(equalTo: questionBackground.leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: questionBackground.trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: questionBackground.bottomAnchor),
      waves.heightAnchor.constraint(equalTo: questionBackground.heightAnchor, multiplier: 0.3),
    ])

    wrapUpIcon.image = Asset.baselineAccessTimeBlack24pt.image
      .withRenderingMode(UIImage.RenderingMode.alwaysTemplate)

    // Styled like the level and SRS chips, with an arrow to show it goes back to the last review.
    previousSubjectButton.backgroundColor = UIColor.white.withAlphaComponent(0.18)
    previousSubjectButton.layer.cornerCurve = .continuous
    previousSubjectButton.accessibilityLabel = "Last review"
    previousSubjectArrow.image = UIImage(systemName: "arrow.uturn.backward",
                                         withConfiguration: UIImage
                                           .SymbolConfiguration(pointSize: 11,
                                                                weight: .bold))
    previousSubjectArrow.tintColor = .white
    previousSubjectArrow.isUserInteractionEnabled = false
    previousSubjectArrow.translatesAutoresizingMaskIntoConstraints = false
    previousSubjectButton.addSubview(previousSubjectArrow)
    NSLayoutConstraint.activate([
      previousSubjectArrow.leadingAnchor.constraint(equalTo: previousSubjectButton.leadingAnchor,
                                                    constant: kPreviousSubjectHorizontalPadding),
      previousSubjectArrow.centerYAnchor.constraint(equalTo: previousSubjectButton.centerYAnchor),
    ])

    nd.add(name: UIResponder.keyboardWillShowNotification) { [weak self] notification in
      self?.keyboardWillShow(notification)
    }
    nd.add(name: UIResponder.keyboardWillHideNotification) { [weak self] _ in
      self?.keyboardWillHide()
    }
    nd.add(name: .GCControllerDidConnect) { [weak self] _ in
      self?.updateGameControllers()
    }
    nd.add(name: .GCControllerDidDisconnect) { [weak self] _ in
      self?.updateGameControllers()
    }

    subjectDetailsView.setup(services: services, delegate: self)
    subjectDetailsView.showAllFieldsCallback = { [weak self] in
      self?.updateGamepadCheatsheet(animated: false)
    }

    answerField.autocapitalizationType = .none
    answerField.delegate = kanaInput
    answerField.addAction(for: .editingChanged) { [weak self] in self?.answerFieldValueDidChange() }

    let showSuccessRate = delegate.showsSuccessRate()
    successRateIcon.isHidden = !showSuccessRate
    successRateLabel.isHidden = !showSuccessRate

    if !showMenuButton {
      menuButton.isHidden = true
    }

    currentFontName = TKMStyle.japaneseFontName
    defaultFontSize = Double(questionLabel.font.pointSize)

    questionLabel.isUserInteractionEnabled = false

    let shortPressRecognizer =
      UITapGestureRecognizer(target: self, action: #selector(didShortPressQuestionLabel))
    questionBackground.addGestureRecognizer(shortPressRecognizer)

    let mainViewTapRecognizer =
      UITapGestureRecognizer(target: self, action: #selector(didTapAnswerArea))
    mainViewTapRecognizer.cancelsTouchesInView = false
    view.addGestureRecognizer(mainViewTapRecognizer)

    let leftSwipeRecognizer = UISwipeGestureRecognizer(target: self,
                                                       action: #selector(didSwipeQuestionLabel))
    leftSwipeRecognizer.direction = .left
    questionBackground.addGestureRecognizer(leftSwipeRecognizer)
    let rightSwipeRecognizer = UISwipeGestureRecognizer(target: self,
                                                        action: #selector(didSwipeQuestionLabel))
    rightSwipeRecognizer.direction = .right
    questionBackground.addGestureRecognizer(rightSwipeRecognizer)

    leftSwipeRecognizer.require(toFail: shortPressRecognizer)
    rightSwipeRecognizer.require(toFail: shortPressRecognizer)

    setupGamepadCheatsheetView()
    resizeViewsForFontSize()
    viewDidLayoutSubviews()
  }

  // MARK: - Header and chips

  private func makeHeaderButton(_ button: UIButton, symbol: String, label: String) {
    var config = UIButton.Configuration.filled()
    config.image = UIImage(systemName: symbol,
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                          weight: .bold))
    config.baseForegroundColor = .white
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
    config.cornerStyle = .capsule
    button.configuration = config
    button.accessibilityLabel = label
    button.translatesAutoresizingMaskIntoConstraints = false
  }

  private func setUpHeader() {
    // The storyboard's stats row, progress bar and menu button are replaced by this header.
    for v: UIView in [progressBar, menuButton, successRateIcon, successRateLabel, doneIcon,
                      doneLabel, queueIcon, queueLabel, wrapUpIcon, wrapUpLabel] {
      v.alpha = 0
    }

    makeHeaderButton(closeButton, symbol: "xmark", label: "End session")
    closeButton.addAction(UIAction { [unowned self] _ in
      self.delegate.tappedCloseButton?(reviewViewController: self, closeButton: self.closeButton)
    }, for: .touchUpInside)
    makeHeaderButton(settingsButton, symbol: "slider.horizontal.3", label: "Quick settings")
    settingsButton.addAction(UIAction { [unowned self] _ in
      self.delegate.tappedMenuButton?(reviewViewController: self, menuButton: self.settingsButton)
    }, for: .touchUpInside)
    if showMenuButton {
      closeButton.isHidden = delegate.tappedCloseButton == nil
    } else {
      // The lessons screen draws its own back button over this corner, so keep the close button's
      // space (invisibly) to stop the progress label sliding underneath it.
      closeButton.alpha = 0
      closeButton.isUserInteractionEnabled = false
      closeButton.accessibilityElementsHidden = true
    }
    settingsButton.isHidden = !showMenuButton

    for label in [headerProgressLabel, headerAccuracyLabel] {
      label.font = UIFont.systemFont(ofSize: 13, weight: .bold)
      label.textColor = .white
    }
    headerAccuracyLabel.textAlignment = .right
    headerAccuracyLabel.isHidden = !delegate.showsSuccessRate()
    headerTrack.backgroundColor = UIColor.white.withAlphaComponent(0.22)
    headerTrack.layer.cornerRadius = 3
    headerTrack.clipsToBounds = true
    headerFill.backgroundColor = .white
    headerFill.layer.cornerRadius = 3

    let labels = UIStackView(arrangedSubviews: [headerProgressLabel, headerAccuracyLabel])
    let middle = UIStackView(arrangedSubviews: [labels, headerTrack])
    middle.axis = .vertical
    middle.spacing = 6
    headerFill.translatesAutoresizingMaskIntoConstraints = false
    headerTrack.addSubview(headerFill)

    let header = UIStackView(arrangedSubviews: [closeButton, middle, settingsButton])
    header.alignment = .center
    header.spacing = 12
    header.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(header)

    headerFillWidth = headerFill.widthAnchor.constraint(equalToConstant: 0)
    // The subject used to sit just below the old stats row; it now sits below this header, which
    // is taller, so it doesn't slide under it when the subject block shrinks.
    var ancestor = questionLabel.superview
    while let v = ancestor {
      for constraint in v.constraints where
        (constraint.firstItem as? UIView) == questionLabel && constraint.firstAttribute == .top {
        constraint.isActive = false
      }
      ancestor = v.superview
    }
    let headerTopToSafeArea = header.topAnchor
      .constraint(equalTo: view.safeAreaLayoutGuide.topAnchor,
                  constant: 4)
    headerTopToSafeArea.priority = .defaultHigh
    NSLayoutConstraint.activate([
      questionLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
      header.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor,
                                  constant: 4),
      // Keep the close button clear of rounded display corners when there is no top safe area
      // (e.g. iPhone Duo, whose status bar sits on the side edge).
      header.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor, constant: 16),
      headerTopToSafeArea,
      // Fixed so the subject below can't stretch it.
      header.heightAnchor.constraint(equalToConstant: 48),
      header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                                      constant: 16),
      header.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                                       constant: -16),
      closeButton.widthAnchor.constraint(equalToConstant: 44),
      closeButton.heightAnchor.constraint(equalToConstant: 44),
      settingsButton.widthAnchor.constraint(equalToConstant: 44),
      settingsButton.heightAnchor.constraint(equalToConstant: 44),
      headerTrack.heightAnchor.constraint(equalToConstant: 6),
      headerFill.leadingAnchor.constraint(equalTo: headerTrack.leadingAnchor),
      headerFill.topAnchor.constraint(equalTo: headerTrack.topAnchor),
      headerFill.bottomAnchor.constraint(equalTo: headerTrack.bottomAnchor),
      headerFillWidth,
    ])
  }

  private func updateHeader(completed: Int, total: Int) {
    let current = min(completed + 1, max(total, 1))
    var text = "\(current) of \(total)"
    if session.wrappingUp {
      text += " · wrapping up"
    }
    headerProgressLabel.text = text
    headerProgressLabel.accessibilityLabel = "Review \(current) of \(total)"
    headerAccuracyLabel.text = "✓ " + session.successRateText
    headerAccuracyLabel.accessibilityLabel = session.successRateText + " correct so far"

    view.layoutIfNeeded()
    let fraction = total == 0 ? 0 : CGFloat(completed) / CGFloat(total)
    headerFillWidth.constant = headerTrack.bounds.width * fraction
    UIView.animate(withDuration: animationDuration) { self.headerTrack.layoutIfNeeded() }
  }

  private func setUpChips() {
    chips.addArrangedSubview(levelChip)
    chips.addArrangedSubview(srsChip)
    chips.spacing = 8
    chips.translatesAutoresizingMaskIntoConstraints = false
    questionBackground.addSubview(chips)
    NSLayoutConstraint.activate([
      chips.centerXAnchor.constraint(equalTo: questionBackground.safeAreaLayoutGuide.centerXAnchor),
      chips.bottomAnchor.constraint(equalTo: questionBackground.bottomAnchor,
                                    constant: -kChipsBottomMargin),
    ])

    // The previous subject pill sits in line with the chips, instead of a fixed distance above the
    // prompt.
    for constraint in view.constraints where
      (constraint.secondItem as? UIView) == previousSubjectButton &&
      constraint.secondAttribute == .bottom {
      constraint.isActive = false
    }
    previousSubjectButton.centerYAnchor.constraint(equalTo: chips.centerYAnchor).isActive = true
  }

  private func updateChips() {
    guard let assignment = session.activeAssignment else { return }
    // Practice items have no level. The SRS stage is only shown if the user asked for the SRS
    // level indicator, since knowing it can bias the answer.
    levelChip.isHidden = assignment.level <= 0
    levelChip.text = "Level \(assignment.level)"
    srsChip.isHidden = Settings.srsLevelIndicatorStyle != .bubble
    srsChip.text = assignment.srsStage.description
    updateChipsInset(subjectDetailsShown: !subjectDetailsView.isHidden)
  }

  private func updateChipsInset(subjectDetailsShown: Bool) {
    let hasChips = !levelChip.isHidden || !srsChip.isHidden
    if hasChips, !subjectDetailsShown {
      let chipsHeight = chips.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
      chipsInset = kChipsBottomMargin + chipsHeight
    } else {
      chipsInset = 0
    }
    updateQuestionLabelBottom()
  }

  private func updateQuestionLabelBottom() {
    questionLabelBottomConstraint.constant = chipsInset + keyboardNudge
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    // Redraw the background gradients if dark/light mode changed.
    if let previousTraitCollection = previousTraitCollection {
      if previousTraitCollection.userInterfaceStyle != traitCollection.userInterfaceStyle {
        questionBackground
          .colors = TKMStyle.gradient(forAssignment: session.activeAssignment)
        promptBackground.colors = session.activeTaskType == .meaning ? TKMStyle
          .meaningGradient : TKMStyle.readingGradient
        updateAnswerFieldStyle()
      }
      if previousTraitCollection.preferredContentSizeCategory != traitCollection
        .preferredContentSizeCategory {
        resizeViewsForFontSize()
      }
    }
  }

  // The reading strip is ink in light mode but paper in dark mode, so in dark mode the answer
  // field on it is drawn as it would be on paper in light mode.
  private func updateAnswerFieldStyle() {
    let isReading = session.activeTaskType == .reading
    let isDark = traitCollection.userInterfaceStyle == .dark
    answerField.isOnInk = isReading && !isDark
    answerField.overrideUserInterfaceStyle = isReading && isDark ? .light : .unspecified
    answerField.keyboardAppearance = isDark ? .dark : .default
  }

  func resizeViewsForFontSize() {
    // Scale the icons based on the system font size.
    let iconSize = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 16.0)
    successRateIconWidthConstraint.constant = iconSize
    doneIconWidthConstraint.constant = iconSize
    queueIconWidthConstraint.constant = iconSize
    wrapUpIconWidthConstraint.constant = iconSize

    // Scale the prompt and answer field heights.
    promptLabelHeightConstraint.constant = UIFontMetrics(forTextStyle: .subheadline)
      .scaledValue(for: 40.0)
    answerFieldHeightConstraint.constant =
      UIFontMetrics(forTextStyle: .title2).scaledValue(for: 64.0)
  }

  // MARK: - Gamepad controls

  private var hasConnectedGameController: Bool {
    !gameControllers.isEmpty
  }

  private var hasAudioForCurrentSubject: Bool {
    guard let subject = session?.activeSubject else { return false }
    return subject.hasVocabulary && !subject.vocabulary.audio.isEmpty
  }

  private func setupGamepadCheatsheetView() {
    gamepadCheatsheetView.translatesAutoresizingMaskIntoConstraints = false
    gamepadCheatsheetView.alpha = 0
    gamepadCheatsheetView.isHidden = true
    view.addSubview(gamepadCheatsheetView)
    view.bringSubviewToFront(gamepadCheatsheetView)

    NSLayoutConstraint.activate([
      gamepadCheatsheetView.topAnchor
        .constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      gamepadCheatsheetView.centerXAnchor
        .constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
      gamepadCheatsheetView.leadingAnchor
        .constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
      gamepadCheatsheetView.trailingAnchor
        .constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
      gamepadCheatsheetView.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
    ])
  }

  private func updateGameControllers() {
    gameControllers = GCController.controllers().filter { $0.extendedGamepad != nil }
    gamepadButtonStates = gameControllers.reduce(into: [:]) { states, controller in
      states[ObjectIdentifier(controller)] = []
    }
    gameControllers.forEach(registerGameController)
    updateGamepadCheatsheet()
  }

  private func unregisterGameControllers() {
    gameControllers.forEach { controller in
      controller.extendedGamepad?.valueChangedHandler = nil
      controller.microGamepad?.valueChangedHandler = nil
      controller.controllerPausedHandler = nil
    }
    gameControllers = []
    gamepadButtonStates = [:]
    updateGamepadCheatsheet(animated: false)
  }

  private func registerGameController(_ controller: GCController) {
    controller.controllerPausedHandler = nil
    controller.extendedGamepad?.valueChangedHandler = { [weak self, weak controller] gamepad, _ in
      guard let self = self, let controller = controller else { return }
      self.handleGamepadButton(controller: controller, key: "a",
                               pressed: gamepad.buttonA.isPressed,
                               action: self.gamepadPrimaryAction)
      self.handleGamepadButton(controller: controller, key: "b",
                               pressed: gamepad.buttonB.isPressed,
                               action: self.gamepadIncorrect)
      self.handleGamepadButton(controller: controller, key: "y",
                               pressed: gamepad.buttonY.isPressed,
                               action: self.gamepadDefer)
      self.handleGamepadButton(controller: controller, key: "x",
                               pressed: gamepad.buttonX.isPressed,
                               action: self.gamepadShowInformation)
      self.handleGamepadButton(controller: controller, key: "rightShoulder",
                               pressed: gamepad.rightShoulder.isPressed,
                               action: self.gamepadPlayAudio)
    }
  }

  private func handleGamepadButton(controller: GCController,
                                   key: String,
                                   pressed: Bool,
                                   action: () -> Void) {
    let controllerID = ObjectIdentifier(controller)
    var pressedButtons = gamepadButtonStates[controllerID] ?? []
    if pressed {
      if !pressedButtons.contains(key) {
        pressedButtons.insert(key)
        gamepadButtonStates[controllerID] = pressedButtons
        action()
      }
    } else if pressedButtons.remove(key) != nil {
      gamepadButtonStates[controllerID] = pressedButtons
    }
  }

  private func gamepadPrimaryAction() {
    guard isAnkiModeActiveForCurrentTask else { return }
    if !subjectDetailsView.isHidden {
      performAfterDismissingAnkiAnswerOptions { [weak self] in
        self?.markCorrect()
        self?.updateGamepadCheatsheetForNextAnswer()
      }
    } else if !isAnimatingSubjectDetailsView {
      submit()
      gamepadCheatsheetAnswersRevealedOverride = true
      updateGamepadCheatsheet(animated: false)
    } else {
      ankiModeCachedSubmit = true
    }
  }

  private func gamepadIncorrect() {
    guard isAnkiModeActiveForCurrentTask, !subjectDetailsView.isHidden else { return }
    performAfterDismissingAnkiAnswerOptions { [weak self] in
      self?.markIncorrect()
      self?.updateGamepadCheatsheetForNextAnswer()
    }
  }

  private func gamepadDefer() {
    guard isAnkiModeActiveForCurrentTask else { return }
    if !subjectDetailsView.isHidden {
      performAfterDismissingAnkiAnswerOptions { [weak self] in
        self?.askAgain()
        self?.updateGamepadCheatsheetForNextAnswer()
      }
    } else if Settings.allowSkippingReviews {
      markAnswer(.AskAgainLater)
      updateGamepadCheatsheetForNextAnswer()
    }
  }

  private func gamepadShowInformation() {
    guard isAnkiModeActiveForCurrentTask, !subjectDetailsView.isHidden,
          subjectDetailsView.canShowAllFields else { return }
    showAllInformation()
    updateGamepadCheatsheet(animated: false)
  }

  private func gamepadPlayAudio() {
    guard isAnkiModeActiveForCurrentTask, !subjectDetailsView.isHidden,
          hasAudioForCurrentSubject else { return }
    playAudio()
  }

  private func presentAnkiAnswerOptionsIfNeeded(force: Bool = false) {
    guard isAnkiModeActiveForCurrentTask, !subjectDetailsView.isHidden,
          presentedViewController == nil, force || !hasConnectedGameController else { return }
    addSynonymButtonPressed(true)
  }

  private func performAfterDismissingAnkiAnswerOptions(_ action: @escaping () -> Void) {
    guard let presentedViewController = presentedViewController,
          presentedViewController is BottomSheetViewController ||
          presentedViewController is UIAlertController else {
      action()
      return
    }

    presentedViewController.dismiss(animated: true) {
      action()
    }
  }

  private func updateGamepadCheatsheet(animated: Bool = true) {
    let shouldShow = isViewLoaded && hasConnectedGameController && isAnkiModeActiveForCurrentTask
    guard shouldShow else {
      if !gamepadCheatsheetView.isHidden {
        gamepadCheatsheetView.alpha = 0
        gamepadCheatsheetView.isHidden = true
      }
      return
    }

    let answersRevealed = gamepadCheatsheetAnswersRevealedOverride ?? !subjectDetailsView.isHidden
    var items: [GamepadCheatsheetView.Item]
    if !answersRevealed {
      items = Settings.allowSkippingReviews
        ? [
          GamepadCheatsheetView.Item(icon: .faceButton("A", 0x55A43B),
                                     title: "Show answer"),
          GamepadCheatsheetView.Item(icon: .faceButton("Y", 0xF1D514),
                                     title: "Skip"),
        ]
        : [
          GamepadCheatsheetView.Item(icon: .faceButton("A", 0x55A43B),
                                     title: "Show answer"),
        ]
    } else {
      items = [
        GamepadCheatsheetView.Item(icon: .faceButton("A", 0x55A43B),
                                   title: "Correct"),
        GamepadCheatsheetView.Item(icon: .faceButton("B", 0xDA1725),
                                   title: "Incorrect"),
        GamepadCheatsheetView.Item(icon: .faceButton("Y", 0xF1D514),
                                   title: "Later"),
      ]
      if subjectDetailsView.canShowAllFields {
        items.append(GamepadCheatsheetView.Item(icon: .faceButton("X", 0x039AC9),
                                                title: "Info"))
      }
      if hasAudioForCurrentSubject {
        items.append(GamepadCheatsheetView.Item(icon: .rightBumper, title: "Audio"))
      }
    }

    gamepadCheatsheetView.setItems(items)
    gamepadCheatsheetView.setVerticalLayout(items.count > 1 && view.bounds.width < 360)
    view.bringSubviewToFront(gamepadCheatsheetView)

    let changes = {
      self.gamepadCheatsheetView.alpha = 1
    }
    gamepadCheatsheetView.isHidden = false
    UIView.animate(withDuration: animated ? 0.16 : 0, animations: changes) { _ in
      self.gamepadCheatsheetView.isHidden = false
    }
  }

  private func updateGamepadCheatsheetForNextAnswer() {
    gamepadCheatsheetAnswersRevealedOverride = false
    updateGamepadCheatsheet(animated: false)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()

    // Fix the extra inset at the top of the subject details view. This isn't necessary after iOS
    // 15.
    if #available(iOS 15.0, *) {} else {
      subjectDetailsView
        .contentInset = UIEdgeInsets(top: -view.safeAreaInsets.top, left: 0, bottom: 0,
                                     right: 0)
    }
    updateGamepadCheatsheet()
  }

  override func viewWillAppear(_ animated: Bool) {
    if !session.hasStarted {
      // This must be done for the first time after the view has been added
      // to the window, since the window may override the userInterfaceStyle.
      randomTask()
    }

    super.viewWillAppear(animated)
    SiriShortcutHelper.shared
      .attachShortcutActivity(self, type: .reviews)
    navigationController?.setNavigationBarHidden(true, animated: false)
    // Coming back from a settings page opened from the quick settings menu closes the menu without
    // animating it, so quickSettingsMenuDidClose() isn't called.
    isKeyboardHiddenForMenu = false
    if subjectDetailsView.isHidden {
      answerField.becomeFirstResponder()
      answerField.reloadInputViews()
    } else {
      subjectDetailsView.becomeFirstResponder()
    }
    updateGameControllers()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    unregisterGameControllers()
    updateGamepadCheatsheet()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    subjectDetailsView.deselectLastSubjectChipTapped()
    if subjectDetailsView.isHidden {
      DispatchQueue.main.async {
        self.focusAnswerField()
      }
    }
  }

  @objc public func focusAnswerField() {
    answerField.becomeFirstResponder()
  }

  // While the quick settings menu is open the layout stays as it was with the keyboard up, so the
  // screen doesn't reflow behind the menu as it slides in, and doesn't jump when the keyboard comes
  // back as it closes.
  private var isKeyboardHiddenForMenu = false

  func quickSettingsMenuWillOpen() {
    isKeyboardHiddenForMenu = true
  }

  // Puts the layout back if the keyboard didn't come back when the menu closed (for example while
  // an answer is shown).
  func quickSettingsMenuDidClose() {
    guard isKeyboardHiddenForMenu else { return }
    isKeyboardHiddenForMenu = false
    if !answerField.isFirstResponder {
      UIView.animate(withDuration: animationDuration) {
        self.resetKeyboardLayout()
        self.view.layoutIfNeeded()
      }
    }
  }

  override var preferredStatusBarStyle: UIStatusBarStyle {
    UIStatusBarStyle.lightContent
  }

  // MARK: - Event handlers

  @objc private func keyboardWillShow(_ notification: Notification) {
    guard let keyboardFrame = notification
      .userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
      let animationDuration = notification
      .userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
      let animationCurve = notification
      .userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int
    else {
      return
    }
    self.animationDuration = animationDuration
    self.animationCurve = UIView.AnimationCurve(rawValue: animationCurve)!

    resizeKeyboard(toHeight: Double(keyboardFrame.size.height))
  }

  private func keyboardWillHide() {
    if isKeyboardHiddenForMenu {
      return
    }
    resetKeyboardLayout()
  }

  private func resetKeyboardLayout() {
    subjectDetailsView.contentInset = .zero
    answerFieldToBottomConstraint.constant = 0
    keyboardNudge = 0
    updateQuestionLabelBottom()
    previousKeyboardInsetHeight = nil
  }

  private func resizeKeyboard(toHeight height: Double) {
    // When the review view is embedded in a lesson view controller, the review view doesn't extend
    // all the way to the bottom - the page selector view is below it.  Take this into account:
    // find out how far the bottom of our UIView is from the bottom of the window, and subtract that
    // distance from the constraint height.
    guard let window = view.window else {
      return
    }
    let viewBottomLeft = view.convert(CGPoint(x: 0.0, y: view.bounds.maxY),
                                      to: window)
    let windowBottom = window.bounds.maxY
    let distanceFromViewBottomToWindowBottom = windowBottom - viewBottomLeft.y
    let insetHeight = max(0, CGFloat(height) - distanceFromViewBottomToWindowBottom)

    answerFieldToBottomConstraint.constant = insetHeight
    lastShownKeyboardInsetHeight = insetHeight

    // When the keyboard changes size by a small amount (the autocorrect bar is shown/hidden) try
    // to avoid moving the question label by offsetting its bottom constraint by the same amount the
    // keyboard moved.
    if let previousKeyboardInsetHeight = previousKeyboardInsetHeight,
       abs(insetHeight - previousKeyboardInsetHeight) <= kSmallKeyboardHeightChange {
      keyboardNudge = previousKeyboardInsetHeight - insetHeight
    } else {
      keyboardNudge = 0
      previousKeyboardInsetHeight = insetHeight
    }
    updateQuestionLabelBottom()

    var subjectDetailsViewInset = subjectDetailsView.contentInset
    subjectDetailsViewInset.bottom = insetHeight
    subjectDetailsView.contentInset = subjectDetailsViewInset

    UIView.beginAnimations(nil, context: nil)
    UIView.setAnimationDuration(animationDuration)
    UIView.setAnimationCurve(animationCurve)
    UIView.setAnimationBeginsFromCurrentState(true)

    view.layoutIfNeeded()

    UIView.commitAnimations()
  }

  override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
    switch StoryboardSegue.Review(segue) {
    case .reviewSummary:
      let vc = segue.destination as! ReviewSummaryViewController
      vc.setup(services: services, items: session.completedReviews)
    case .subjectDetails:
      let vc = segue.destination as! SubjectDetailsViewController
      vc.setup(services: services, subject: sender as! TKMSubject)
    default:
      break
    }
  }

  private func endLiveActivity() {
    if #available(iOS 16.2, *) {
      ReviewLiveActivityManager.shared.end(sessionID: liveActivitySessionID)
    }
  }

  @objc public func endReviewSession() {
    endLiveActivity()
    if session.completedReviews.isEmpty {
      // There's nothing to show in the summary.
      navigationController?.popToRootViewController(animated: true)
      return
    }
    perform(segue: StoryboardSegue.Review.reviewSummary, sender: self)
  }

  // MARK: - Setup

  private func randomTask() {
    if session.activeQueueLength == 0 {
      endLiveActivity()
      delegate.finishedAllReviewItems(self)
      return
    }

    // Choose a random task from the active queue.
    session.nextTask()

    updateViewForCurrentTask()
    updateGamepadCheatsheet()
  }

  private func updateViewForCurrentTask(updateFirstResponder: Bool = true) {
    TKMStyle.withTraitCollection(traitCollection) {
      // Update the progress labels.
      let queueLength = Int(session.activeQueueLength + session.reviewQueueLength)
      let doneText = String(session.reviewsCompleted)
      let queueText = String(queueLength)
      let wrapUpText = String(session.activeQueueLength)

      // Update the progress bar.
      let totalLength = queueLength + session.reviewsCompleted
      updateHeader(completed: session.reviewsCompleted, total: totalLength)
      if #available(iOS 16.2, *), !isPracticeSession, delegate.showsLiveActivity?() == true {
        ReviewLiveActivityManager.shared.setProgress(sessionID: liveActivitySessionID,
                                                     completed: session.reviewsCompleted,
                                                     total: totalLength)
      }
      updateChips()
      if totalLength == 0 {
        progressBar.setProgress(0.0, animated: true)
      } else {
        progressBar.setProgress(Float(session.reviewsCompleted) / Float(totalLength),
                                animated: true)
      }

      // Fill the question labels.
      var subjectTypePrompt: String
      var taskTypePrompt: String
      var promptGradient: [CGColor]
      var promptTextColor: UIColor
      var promptColor: UIColor
      var taskTypePlaceholder: String

      switch session.activeAssignment.subjectType {
      case .kanji:
        subjectTypePrompt = "Kanji"
      case .radical:
        subjectTypePrompt = "Radical"
      case .vocabulary:
        subjectTypePrompt = "Vocabulary"
      default:
        fatalError()
      }
      switch session.activeTaskType! {
      case .meaning:
        kanaInput.enabled = false
        taskTypePrompt = session.activeAssignment.subjectType == .radical ? "Name" : "Meaning"
        promptGradient = TKMStyle.meaningGradient
        promptColor = TKMStyle.meaningColor1
        promptTextColor = kMeaningTextColor
        taskTypePlaceholder = "Your Response"
        if isAnkiModeActiveForCurrentTask {
          taskTypePlaceholder = "Show answer"
        }
      case .reading:
        kanaInput.enabled = true
        taskTypePrompt = "Reading"
        promptGradient = TKMStyle.readingGradient
        promptColor = TKMStyle.readingColor1
        promptTextColor = kReadingTextColor
        taskTypePlaceholder = "答え"
        if isAnkiModeActiveForCurrentTask {
          taskTypePlaceholder = "答えを見せる"
        }
      }

      if session.activeAssignment.subjectType != .radical,
         isAnkiModeActiveForCurrentTask,
         Settings.ankiModeCombineReadingMeaning {
        taskTypePrompt = Settings.meaningFirst ? "Meaning + Reading" : "Reading + Meaning"
      }

      // Choose a random font.
      currentFontName = randomFont(thatCanRenderText: session.activeSubject.japanese)

      let boldFont = UIFont.boldSystemFont(ofSize: promptLabel!.font.pointSize)
      let prompt = NSMutableAttributedString(string: subjectTypePrompt + " " + taskTypePrompt)
      prompt.setAttributes([NSAttributedString.Key.font: boldFont],
                           range: NSRange(location: prompt.length - taskTypePrompt.count,
                                          length: taskTypePrompt.count))

      // Text color.
      promptLabel!.textColor = promptTextColor

      // Submit button.
      if Settings.allowSkippingReviews {
        // Change the skip button icon.
        submitButton.setImage(skipImage, for: .normal)
        submitButton.isEnabled = true
        submitButton.isHidden = false
      } else if isAnkiModeActiveForCurrentTask {
        // Hide the submit button in Anki mode if skipping reviews are off
        submitButton.isHidden = true
      } else {
        // Normal mode: button visible but disabled until text entered
        submitButton.setImage(tickImage, for: .normal)
        submitButton.isEnabled = false
        submitButton.isHidden = false
      }

      // Background gradients.
      questionBackground
        .animateColors(to: TKMStyle.gradient(forAssignment: session.activeAssignment),
                       duration: animationDuration)
      promptBackground.animateColors(to: promptGradient, duration: animationDuration)
      // The page behind the subject's rounded corners and the answer field matches the prompt.
      UIView.animate(withDuration: animationDuration) { self.view.backgroundColor = promptColor }

      // Accessibility.
      successRateLabel.accessibilityLabel = session.successRateText + " correct so far"
      doneLabel.accessibilityLabel = doneText + " done"
      queueLabel.accessibilityLabel = queueText + " remaining"
      questionLabel.accessibilityLabel = "Japanese " + subjectTypePrompt + ". Question"
      levelLabel.accessibilityLabel = "srs level \(session.activeAssignment.srsStage)"

      answerField.text = nil
      answerField.textColor = TKMStyle.Color.label
      answerField.backgroundColor = .clear
      updateAnswerFieldStyle()
      answerField.placeholder = taskTypePlaceholder
      if let firstReading = session.activeSubject.primaryReadings.first {
        kanaInput.alphabet = (firstReading.hasType && firstReading.type == .onyomi &&
          Settings.useKatakanaForOnyomi) ? .katakana : .hiragana
      } else {
        kanaInput.alphabet = .hiragana
      }

      answerField.useJapaneseKeyboard = Settings
        .autoSwitchKeyboard && session.activeTaskType == .reading

      // The SRS dots are only visible in the dots style, but they're set in the bubble style too
      // because the level-up animation explodes them.
      levelLabel.alpha = Settings.srsLevelIndicatorStyle == .dots ? 1 : 0
      if Settings.srsLevelIndicatorStyle != .none {
        levelLabel.attributedText = getDots(stage: session.activeAssignment.srsStage)
      } else {
        levelLabel.attributedText = nil
      }

      let setupContextFunc = {
        (ctx: AnimationContext) in
        let fontSize = self.questionLabelFontSize()
        let questionText = japaneseText(self.session.activeSubject, imageSize: fontSize * 0.85)
        if !(self.questionLabel.attributedText?.isEqual(to: questionText) ?? false) ||
          self.questionLabel.font.fontName != self.currentFontName ||
          self.questionLabel.font.pointSize != fontSize {
          ctx.addFadingLabel(original: self.questionLabel!)
          self.questionLabel.font = UIFont(name: self.currentFontName, size: fontSize)
          self.questionLabel.attributedText = questionText
        }
        // The old stats labels are hidden behind the header, so they're updated without the fade
        // (which would make them visible again).
        self.wrapUpLabel.text = wrapUpText
        self.successRateLabel.text = self.session.successRateText
        self.doneLabel.text = doneText
        self.queueLabel.text = queueText
        if self.promptLabel.attributedText?.string != prompt.string {
          ctx.addFadingLabel(original: self.promptLabel!)
          self.promptLabel.attributedText = prompt
        }
      }
      animateSubjectDetailsView(shown: false, setupContextFunc: setupContextFunc,
                                updateFirstResponder: updateFirstResponder)
    }
  }

  // MARK: - Random fonts

  func fontsThatCanRenderText(_ text: String, exclude: [String]?) -> [String] {
    var availableFonts: [String] = []

    for filename in Settings.selectedFonts {
      if let font = services.fontLoader.font(fileName: filename) {
        if let ex = exclude, ex.contains(font.fontName) {
          continue
        }
        if font.canRender(text) {
          availableFonts.append(font.fontName)
        }
      }
    }

    return availableFonts
  }

  func nextCustomFont(thatCanRenderText _: String) -> String? {
    if let availableFonts = availableFonts,
       let index = availableFonts.firstIndex(of: currentFontName) {
      if index + 1 >= availableFonts.count {
        return availableFonts.first
      } else {
        return availableFonts[index + 1]
      }
    }
    return nil
  }

  func previousCustomFont(thatCanRenderText _: String) -> String? {
    if let availableFonts = availableFonts,
       let index = availableFonts.firstIndex(of: currentFontName) {
      if index == 0 {
        return availableFonts.last
      } else {
        return availableFonts[index - 1]
      }
    }
    return nil
  }

  func randomFont(thatCanRenderText text: String) -> String {
    if delegate.allowsCustomFonts() {
      // Re-set the supported fonts when we pick a random one as that is the first
      // step.
      availableFonts = fontsThatCanRenderText(text, exclude: nil).sorted()
      return availableFonts?.randomElement() ?? TKMStyle.japaneseFontName
    } else {
      return TKMStyle.japaneseFontName
    }
  }

  // MARK: - Animation

  private func animateSubjectDetailsView(shown: Bool,
                                         setupContextFunc: ((AnimationContext) -> Void)?,
                                         updateFirstResponder: Bool) {
    let cheats = delegate.allowsCheats(forReviewItem: session.activeTask)

    if shown {
      subjectDetailsView.isHidden = false
      if cheats, !isAnkiModeActiveForCurrentTask {
        addSynonymButton.isHidden = false
      }
      if isAnkiModeActiveForCurrentTask, Settings.allowSkippingReviews {
        submitButton.isHidden = true
      } else if !isAnkiModeActiveForCurrentTask {
        // Normal mode: show submit button to continue after incorrect answer
        submitButton.isHidden = false
        submitButton.isEnabled = true
      }
    } else {
      if previousSubject != nil {
        previousSubjectLabel?.isHidden = false
        previousSubjectButton.isHidden = false
      }
      if isAnkiModeActiveForCurrentTask, Settings.allowSkippingReviews {
        submitButton.isHidden = false
      }
    }

    // Change the submit button icon.
    let submitButtonImage = shown ? forwardArrowImage :
      (Settings.allowSkippingReviews ? skipImage : tickImage)
    submitButton.setImage(submitButtonImage, for: .normal)

    // We have to do the UIView animation this way (rather than using the block syntax) so we can
    // set
    // UIViewAnimationCurve.  Create a context to pass to the stop selector.
    let context = AnimationContext(cheats: cheats, subjectDetailsViewShown: shown)
    if let setupContextFunc = setupContextFunc {
      setupContextFunc(context)
    }

    isAnimatingSubjectDetailsView = true

    UIView.beginAnimations(nil, context: Unmanaged.passRetained(context).toOpaque())
    UIView.setAnimationDelegate(self)
    UIView.setAnimationDidStop(#selector(animationDidStop(animationID:finished:context:)))
    UIView.setAnimationDuration(animationDuration)
    UIView.setAnimationCurve(animationCurve)
    UIView.setAnimationBeginsFromCurrentState(false)

    // Constraints.
    answerFieldToBottomConstraint.isActive = !shown
    if shown {
      keyboardNudge = 0
    } else if updateFirstResponder, !isAnkiModeActiveForCurrentTask, !answerField.isFirstResponder,
              let keyboardInsetHeight = lastShownKeyboardInsetHeight {
      // The keyboard is about to reappear, but keyboardWillShow arrives after this layout pass.
      // Without this the answer field would animate towards the bottom of the screen, then the
      // keyboard's own animation would be added on top, making the question overshoot and
      // bounce back up.  Move it straight to where the keyboard will put it instead.
      answerFieldToBottomConstraint.constant = keyboardInsetHeight
    }
    updateChipsInset(subjectDetailsShown: shown)

    // Enable/disable the answer field, and set its first responder status.
    // This makes the keyboard appear or disappear immediately.  We need this animation to happen
    // here so it's in sync with the others.
    unlockAnswerField()
    answerField.isEnabled = !shown && !isAnkiModeActiveForCurrentTask
    if updateFirstResponder {
      if !shown, !isAnkiModeActiveForCurrentTask {
        answerField.becomeFirstResponder()
      } else {
        answerField.resignFirstResponder()
      }
    }

    // There's no room for the chips while the subject block is shrunk.
    chips.alpha = shown ? 0 : 1

    // Scale the text in the question label.
    let scale = shown ? 0.7 : 1.0
    questionLabel.transform = CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale))

    view.layoutIfNeeded()

    context.animateFadingLabels()

    // Fade the controls.
    subjectDetailsView.alpha = shown ? 1.0 : 0.0
    if cheats {
      addSynonymButton.alpha = shown ? 1.0 : 0.0
    }
    revealAnswerButton.alpha = 0.0
    previousSubjectLabel?.alpha = shown ? 0.0 : 1.0
    previousSubjectButton.alpha = shown ? 0.0 : 1.0

    // Change the foreground color of the answer field.
    answerField.textColor = shown ? TKMStyle.Color.accent : TKMStyle.Color.label

    // Scroll to the top.
    subjectDetailsView
      .setContentOffset(CGPoint(x: 0, y: -subjectDetailsView.contentInset.top), animated: false)

    updateGamepadCheatsheet()

    UIView.commitAnimations()
  }

  @objc func animationDidStop(animationID _: NSString,
                              finished _: NSNumber,
                              context: UnsafeMutableRawPointer) {
    let ctx = Unmanaged<AnimationContext>.fromOpaque(context).takeRetainedValue()

    isAnimatingSubjectDetailsView = false

    revealAnswerButton.isHidden = true
    if ctx.subjectDetailsViewShown {
      previousSubjectLabel?.isHidden = true
      previousSubjectButton.isHidden = true
    } else {
      subjectDetailsView.isHidden = true
      if ctx.cheats {
        addSynonymButton.isHidden = true
      }
    }

    // This makes sure taps are still processed and not ignored, even when the closing animation
    // after a button press was not completed
    if isAnkiModeActiveForCurrentTask, ankiModeCachedSubmit { submit() }
    gamepadCheatsheetAnswersRevealedOverride = nil
    updateGamepadCheatsheet(animated: false)
  }

  // MARK: - Previous subject button

  func animateLabelToPreviousSubjectButton(_ label: UILabel) {
    guard previousSubject != nil else {
      return
    }

    let oldLabelCenter = label.center
    let labelBounds = CGRect(origin: CGPoint.zero, size: label.sizeThatFits(CGSize.zero))
    label.bounds = labelBounds
    label.center = oldLabelCenter

    let scale = kPreviousSubjectFontSize / label.font.pointSize
    let arrowWidth = previousSubjectArrow.intrinsicContentSize.width + kPreviousSubjectArrowSpacing
    let newButtonWidth = kPreviousSubjectHorizontalPadding * 2 + arrowWidth +
      labelBounds.size.width * scale
    // At least as tall as the level chip it sits in line with.
    let newButtonHeight = max(levelChip.intrinsicContentSize.height,
                              kPreviousSubjectVerticalPadding * 2 + labelBounds.size.height * scale)

    view.layoutIfNeeded()
    UIView.animate(withDuration: kPreviousSubjectAnimationDuration,
                   delay: 0.0,
                   options: .curveEaseOut,
                   animations: {
                     label
                       .transform = CGAffineTransform(scaleX: scale, y: scale)

                     label.translatesAutoresizingMaskIntoConstraints = false
                     let centerYConstraint =
                       NSLayoutConstraint(item: label,
                                          attribute: .centerY,
                                          relatedBy: .equal,
                                          toItem: self.previousSubjectButton,
                                          attribute: .centerY,
                                          multiplier: 1.0,
                                          constant: 0)
                     let centerXConstraint =
                       NSLayoutConstraint(item: label,
                                          attribute: .centerX,
                                          relatedBy: .equal,
                                          toItem: self.previousSubjectButton,
                                          attribute: .centerX,
                                          multiplier: 1.0,
                                          constant: arrowWidth / 2)
                     self.view.addConstraints([centerXConstraint, centerYConstraint])

                     self.previousSubjectButtonWidthConstraint.constant = newButtonWidth
                     self.previousSubjectButtonHeightConstraint.constant = newButtonHeight
                     self.view.layoutIfNeeded()

                     self.previousSubjectButton.layer.cornerRadius = newButtonHeight / 2
                     self.previousSubjectButton.alpha = 1.0

                     self.previousSubjectLabel?.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                     self.previousSubjectLabel?.alpha = 0.01
                   }) { (_: Bool) in
      self.previousSubjectLabel?.removeFromSuperview()
      self.previousSubjectLabel = label
    }
  }

  @IBAction func previousSubjectButtonPressed(_: Any) {
    perform(segue: StoryboardSegue.Review.subjectDetails, sender: previousSubject)
  }

  // MARK: - Question label fonts

  func setCustomQuestionLabelFont(useCustomFont: Bool) {
    let fontName = useCustomFont ? currentFontName! : TKMStyle.japaneseFontName
    questionLabel.font = UIFont(name: fontName, size: questionLabelFontSize())
  }

  @objc func didShortPressQuestionLabel(_: UITapGestureRecognizer) {
    toggleFont()
    if isAnkiModeActiveForCurrentTask {
      if !isAnimatingSubjectDetailsView { submit() }
      else { ankiModeCachedSubmit = true }
    }
  }

  @objc func didTapAnswerArea(_ recognizer: UITapGestureRecognizer) {
    if isAnkiModeActiveForCurrentTask {
      // Ignore taps in the top portion of the screen (menu area)
      let location = recognizer.location(in: view)
      let topSafeArea = view.safeAreaInsets.top
      if location.y < topSafeArea + 100 { // 100pt buffer for menu button area
        return
      }

      // Ignore taps on interactive elements (previous subject button, audio buttons, etc.)
      if let hitView = view.hitTest(location, with: nil), hitView !== view {
        var current: UIView? = hitView
        while let v = current, v !== view, v !== questionBackground {
          if v is UIControl ||
            (subjectDetailsView.isHidden && v.gestureRecognizers?.isEmpty == false) {
            return
          }
          current = v.superview
        }
      }

      if !subjectDetailsView.isHidden {
        presentAnkiAnswerOptionsIfNeeded(force: true)
        return
      }

      if !isAnimatingSubjectDetailsView { submit() }
      else { ankiModeCachedSubmit = true }
    }
  }

  @objc func didSwipeQuestionLabel(_ sender: UISwipeGestureRecognizer) {
    if sender.direction == .left {
      showNextCustomFont()
    } else if sender.direction == .right {
      showPreviousCustomFont()
    }
  }

  @objc func showNextCustomFont() {
    currentFontName = nextCustomFont(thatCanRenderText: session.activeSubject.japanese) ??
      TKMStyle.japaneseFontName
    setCustomQuestionLabelFont(useCustomFont: true)
  }

  @objc func showPreviousCustomFont() {
    currentFontName = previousCustomFont(thatCanRenderText: session.activeSubject.japanese) ??
      TKMStyle.japaneseFontName
    setCustomQuestionLabelFont(useCustomFont: true)
  }

  func questionLabelFontSize() -> CGFloat {
    TKMStyle.reviewSubjectFontSize(baseSize: CGFloat(defaultFontSize))
  }

  @objc func toggleFont() {
    let useCustomFont = questionLabel.font.fontName == TKMStyle.japaneseFontName
    setCustomQuestionLabelFont(useCustomFont: useCustomFont)
  }

  // MARK: - Menu button

  @IBAction func menuButtonPressed(_: Any) {
    delegate.tappedMenuButton?(reviewViewController: self, menuButton: menuButton)
  }

  func quickSettingsChanged() {
    waves.isHidden = !Settings.showWavesBackground
    if subjectDetailsView.isHidden {
      updateViewForCurrentTask(updateFirstResponder: false)
    }
  }

  // MARK: - Wrapping up

  @objc public var wrappingUp: Bool {
    get {
      session.wrappingUp
    }
    set {
      session.wrappingUp = newValue
      wrapUpIcon.isHidden = !newValue
      wrapUpLabel.isHidden = !newValue
      if newValue {
        randomTask()
      } else {
        let remaining = Int(session.activeQueueLength + session.reviewQueueLength)
        updateHeader(completed: session.reviewsCompleted,
                     total: remaining + session.reviewsCompleted)
      }
    }
  }

  // MARK: - Submitting answers

  func answerFieldValueDidChange() {
    let text = answerField.text!.trimmingCharacters(in: .whitespaces)

    if Settings.allowSkippingReviews {
      let newImage = text.isEmpty ? skipImage : tickImage
      UIView
        .transition(with: submitButton, duration: 0.1,
                    options: .transitionCrossDissolve, animations: {
                      self.submitButton.setImage(newImage, for: .normal)
                    }, completion: nil)
    }
    submitButton.isEnabled = Settings
      .allowSkippingReviews || isAnkiModeActiveForCurrentTask || !text.isEmpty
  }

  func textField(_ field: UITextField, shouldChangeCharactersIn _: NSRange,
                 replacementString _: String) -> Bool {
    if isShowingWrongAnswer {
      return false
    }
    DispatchQueue.main.async {
      self.answerFieldValueDidChange()
    }
    let style = NSMutableParagraphStyle()
    style.alignment = NSTextAlignment.center
    field.typingAttributes = [.paragraphStyle: style]
    return true
  }

  @IBAction func submitButtonPressed(_: Any) {
    enterKeyPressed()
  }

  func textFieldShouldReturn(_: UITextField) -> Bool {
    enterKeyPressed()

    // Keep the cursor in the text field except when subject details are displayed.
    return !subjectDetailsView.isHidden
  }

  @objc func enterKeyPressed() {
    if !submitButton.isEnabled {
      return
    }
    if Settings.allowSkippingReviews,
       answerField.text!.trimmingCharacters(in: .whitespaces).isEmpty {
      markAnswer(.AskAgainLater)
      return
    }
    if !answerField.isEnabled || isShowingWrongAnswer, !isAnkiModeActiveForCurrentTask {
      if !subjectDetailsView.isHidden {
        subjectDetailsView.saveStudyMaterials()
      }
      randomTask()
    } else {
      submit()
    }
  }

  /// Used during wrong answers to reset the text field.
  @objc func backspaceKeyPressed() {
    answerField.text = nil
    answerField.textColor = TKMStyle.Color.label
    answerField.isEnabled = true
    unlockAnswerField()
    answerField.becomeFirstResponder()
  }

  private func unlockAnswerField() {
    isShowingWrongAnswer = false
    answerField.tintColor = nil
  }

  func submit() {
    if isAnkiModeActiveForCurrentTask {
      ankiModeCachedSubmit = false
      // Mark the answer incorrect to show the details. This can still be overriden.
      let answersRevealed = !subjectDetailsView.isHidden
      if !answersRevealed { markAnswer(.Incorrect) }
      if Settings.showAnswerImmediately || answersRevealed { presentAnkiAnswerOptionsIfNeeded() }
      return
    }

    answerField.text = AnswerChecker.normalizedString(answerField.text ?? "",
                                                      taskType: session.activeTaskType,
                                                      alphabet: kanaInput.alphabet)
    let result = AnswerChecker.checkAnswer(answerField.text!,
                                           subject: session.activeSubject,
                                           studyMaterials: session.activeStudyMaterials,
                                           taskType: session.activeTaskType,
                                           localCachingClient: services.localCachingClient)

    switch result {
    case .Precise:
      markAnswer(.Correct)
    case .Imprecise:
      if Settings.exactMatch { shakeView(answerField) }
      else { markAnswer(.Correct) }
    case .Incorrect:
      markAnswer(.Incorrect)
    case .OtherKanjiReading:
      shakeView(answerField)
    case let .MismatchingOkurigana(ranges):
      highlightAndShakeAnswer(ranges: ranges)
    case let .ContainsInvalidCharacters(ranges):
      highlightAndShakeAnswer(ranges: ranges)
    case .IsReadingButWantMeaning:
      shakeView(answerField)

      // The user knows the reading so mark it correct if they haven't done it yet.
      session.activeTask.answeredReading = true
    }
  }

  func highlightAndShakeAnswer(ranges: [NSRange]) {
    let text = NSMutableAttributedString(string: answerField.text!)
    for range in ranges {
      text.addAttribute(.foregroundColor, value: TKMStyle.Color.accent, range: range)
    }
    answerField.attributedText = text

    shakeView(answerField)
  }

  func shakeView(_ view: UIView) {
    let animation = CABasicAnimation(keyPath: "position")
    animation.duration = 0.1
    animation.repeatCount = 3
    animation.autoreverses = true
    animation.fromValue = NSValue(cgPoint: CGPoint(x: view.center.x - 10, y: view.center.y))
    animation.toValue = NSValue(cgPoint: CGPoint(x: view.center.x + 10, y: view.center.y))

    view.layer.add(animation, forKey: nil)
  }

  private func markAnswer(_ result: AnswerResult) {
    if result == .AskAgainLater {
      // Take the task out of the queue so it comes back later.
      session.moveActiveTaskToEnd()
      randomTask()
      return
    }

    if result.correct {
      hapticGenerator.impactOccurred()
      hapticGenerator.prepare()
    }
    if result == .Exclude {
      // Take the task out of the queue
      session.excludeTask()
      randomTask()
      return
    }

    // Mark the task.
    var marked = session.markAnswer(result, isPracticeSession: isPracticeSession)

    // Show a new task if it was correct.
    if result != .Incorrect {
      if !marked.subjectFinished,
         session.activeAssignment.subjectType != .radical, // or kana mode?
         isAnkiModeActiveForCurrentTask,
         Settings.ankiModeCombineReadingMeaning {
        marked = session.markOtherHalfCorrect(isPracticeSession: isPracticeSession)
      }

      if Settings.playAudioAutomatically,
         let subject = session.activeSubject,
         session.activeTaskType == .reading || subject.readings.isEmpty,
         subject.hasVocabulary, !subject.vocabulary.audio.isEmpty {
        services.audio.play(subjectID: subject.id, delegate: nil)
      }

      var previousSubjectLabel: UILabel?
      if marked.subjectFinished, showSubjectHistory {
        previousSubjectLabel = copyLabel(questionLabel)
        previousSubject = session.activeSubject
      }
      randomTask()
      if result.correct {
        // We must start the success animations *after* all the UI elements have been moved to their
        // new locations by randomTask(), so that, for example, the success sparkles animate from
        // the final position of the answerField, not the original position.
        SuccessAnimation.run(answerField: answerField, plusOneLabel: headerProgressLabel,
                             container: view, srsLevelLabel: levelLabel,
                             isSubjectFinished: marked.subjectFinished,
                             didLevelUp: marked.didLevelUp, newSrsStage: marked.newSrsStage)
      }

      if let previousSubjectLabel = previousSubjectLabel {
        animateLabelToPreviousSubjectButton(previousSubjectLabel)
      }
      return
    }

    // Otherwise show the correct answer.
    if !Settings.showAnswerImmediately, !isAnkiModeActiveForCurrentTask {
      revealAnswerButton.isHidden = false
      isShowingWrongAnswer = true
      answerField.tintColor = .clear
      UIView.animate(withDuration: animationDuration,
                     animations: {
                       self.answerField.textColor = TKMStyle.Color.accent
                       self.revealAnswerButton.alpha = 1.0
                       self.submitButton.setImage(self.forwardArrowImage, for: .normal)
                     })
    } else {
      revealAnswerButtonPressed(revealAnswerButton!)
    }
  }

  @IBAction func revealAnswerButtonPressed(_: Any) {
    let task = Settings.showFullAnswer ? nil : session.activeTask
    subjectDetailsView.update(withSubject: session.activeSubject,
                              studyMaterials: session.activeStudyMaterials,
                              assignment: session.activeAssignment, task: task)

    let setupContextFunc = { (ctx: AnimationContext) in
      if self.questionLabel.font.fontName != TKMStyle.japaneseFontName {
        ctx.addFadingLabel(original: self.questionLabel)
        self.questionLabel.font = UIFont(name: TKMStyle.japaneseFontName,
                                         size: self.questionLabelFontSize())
      }
    }
    animateSubjectDetailsView(shown: true, setupContextFunc: setupContextFunc,
                              updateFirstResponder: true)
  }

  // MARK: - Ignoring incorrect answers

  @IBAction func addSynonymButtonPressed(_: Any) {
    var actions: [BottomSheetAction] = []

    actions.append(BottomSheetAction(title: "My answer was correct") { [weak self] in
      self?.markCorrect()
    })

    if isAnkiModeActiveForCurrentTask {
      actions.append(BottomSheetAction(title: "My answer was incorrect") { [weak self] in
        self?.markIncorrect()
      })
    }

    actions.append(BottomSheetAction(title: "Ask again later") { [weak self] in
      self?.askAgain()
    })

    if session.activeSubject.subjectType == .vocabulary && Settings.allowExcludeItems {
      actions.append(BottomSheetAction(title: "Exclude this item") { [weak self] in
        self?.exclude()
      })
    }

    if session.activeTaskType == .meaning {
      actions.append(BottomSheetAction(title: "Add synonym") { [weak self] in
        self?.addSynonym()
      })
    }

    let dialogTitle = isAnkiModeActiveForCurrentTask ? nil : "Ignore incorrect answer?"
    let dialogMessage = isAnkiModeActiveForCurrentTask ? nil :
      "Don't cheat!  Only use this if you promise you knew the correct answer."

    // Use custom bottom sheet on iPhone, standard action sheet on iPad
    if traitCollection.userInterfaceIdiom == .pad {
      let c = UIAlertController(title: dialogTitle, message: dialogMessage,
                                preferredStyle: .actionSheet)
      if let popover = c.popoverPresentationController {
        popover.sourceView = answerField
        popover.sourceRect = CGRect(x: answerField.bounds.midX, y: answerField.bounds.maxY,
                                    width: 0, height: 0)
        popover.permittedArrowDirections = .up
      }

      for action in actions {
        let style: UIAlertAction.Style
        switch action.style {
        case .default: style = .default
        case .destructive: style = .destructive
        case .cancel: style = .cancel
        }
        c.addAction(UIAlertAction(title: action.title, style: style) { _ in
          action.handler?()
        })
      }
      c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
      present(c, animated: true, completion: nil)
    } else {
      let sheet = BottomSheetViewController(title: dialogTitle, message: dialogMessage,
                                            actions: actions)
      present(sheet, animated: false, completion: nil)
    }
  }

  @objc func markCorrect() {
    markAnswer(.OverrideAnswerCorrect)
  }

  // ⌘C copies the selected text if the user has selected something in the subject details view,
  // otherwise it marks the answer correct.
  @objc func commandCPressed() {
    if let textView = selectedTextView(in: subjectDetailsView) {
      textView.copy(nil)
    } else {
      markCorrect()
    }
  }

  private func selectedTextView(in view: UIView) -> UITextView? {
    if let textView = view as? UITextView, textView.isSelectable,
       textView.selectedRange.length > 0 {
      return textView
    }
    for subview in view.subviews {
      if let textView = selectedTextView(in: subview) {
        return textView
      }
    }
    return nil
  }

  @objc func markIncorrect() {
    randomTask()
  }

  @objc func askAgain() {
    markAnswer(.AskAgainLater)
  }

  @objc func exclude() {
    session.setExclude(true)
    markAnswer(.Exclude)
  }

  @objc func addSynonym() {
    if let text = answerField.text {
      session.addSynonym(text)
    }
    markAnswer(.OverrideAnswerCorrect)
  }

  // For no particularly apparent reason, this seemingly pointless implementation
  // means that holding down the command key after (say) pressing ⌘C does not
  // repeat the action continuously on all subsequent reviews
  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    super.canPerformAction(action, withSender: sender)
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    perform(segue: StoryboardSegue.Review.subjectDetails, sender: subject)
  }

  // MARK: - Keyboard navigation

  override var canBecomeFirstResponder: Bool {
    true
  }

  override var keyCommands: [UIKeyCommand]? {
    let keyboardEnter = UIKeyCommand(input: "\r",
                                     modifierFlags: [],
                                     action: #selector(enterKeyPressed),
                                     discoverabilityTitle: "Continue")
    let numericKeyPadEnter = UIKeyCommand(input: "\u{3}",
                                          modifierFlags: [],
                                          action: #selector(enterKeyPressed),
                                          discoverabilityTitle: "Continue")
    var keyCommands: [UIKeyCommand] = []

    if !answerField.isEnabled || isShowingWrongAnswer, subjectDetailsView.isHidden {
      // Continue when a wrong answer has been entered but the subject details view is hidden.
      keyCommands.append(UIKeyCommand(input: "\u{8}",
                                      modifierFlags: [],
                                      action: #selector(backspaceKeyPressed),
                                      discoverabilityTitle: "Clear wrong answer"))
      if !answerField.isFirstResponder {
        keyCommands.append(contentsOf: [keyboardEnter, numericKeyPadEnter])
      }
    }

    if !subjectDetailsView.isHidden {
      // Key commands when showing the detail view
      keyCommands.append(contentsOf: [UIKeyCommand(input: " ",
                                                   modifierFlags: [],
                                                   action: #selector(showAllInformation),
                                                   discoverabilityTitle: "Show all information"),
                                      UIKeyCommand(input: "j", modifierFlags: [],
                                                   action: #selector(playAudio)),
                                      UIKeyCommand(input: "a",
                                                   modifierFlags: [.command],
                                                   action: #selector(askAgain),
                                                   discoverabilityTitle: "Ask again later"),
                                      UIKeyCommand(input: "c",
                                                   modifierFlags: [.command],
                                                   action: #selector(commandCPressed),
                                                   discoverabilityTitle: "Mark correct"),
                                      UIKeyCommand(input: "c",
                                                   modifierFlags: [.control],
                                                   action: #selector(markCorrect)),
                                      UIKeyCommand(input: "i",
                                                   modifierFlags: [.command],
                                                   action: #selector(markIncorrect),
                                                   discoverabilityTitle: "Mark incorrect"),
                                      UIKeyCommand(input: "i",
                                                   modifierFlags: [.control],
                                                   action: #selector(markIncorrect)),
                                      UIKeyCommand(input: "s",
                                                   modifierFlags: [.command],
                                                   action: #selector(addSynonym),
                                                   discoverabilityTitle: "Add as synonym"),
                                      keyboardEnter,
                                      numericKeyPadEnter])
    } else {
      if !revealAnswerButton.isHidden {
        keyCommands.append(UIKeyCommand(input: "f",
                                        modifierFlags: [],
                                        action: #selector(revealAnswerButtonPressed),
                                        discoverabilityTitle: "Reveal answer"))
      }
    }

    if Settings.selectedFonts.count > 0 {
      keyCommands.append(UIKeyCommand(input: "\t",
                                      modifierFlags: [],
                                      action: #selector(toggleFont),
                                      discoverabilityTitle: "Toggle font"))
      keyCommands.append(UIKeyCommand(input: UIKeyCommand.inputRightArrow,
                                      modifierFlags: [],
                                      action: #selector(showNextCustomFont),
                                      discoverabilityTitle: "Next font"))
      keyCommands.append(UIKeyCommand(input: UIKeyCommand.inputLeftArrow,
                                      modifierFlags: [],
                                      action: #selector(showPreviousCustomFont),
                                      discoverabilityTitle: "Previous font"))
    }
    if !previousSubjectButton.isHidden {
      keyCommands.append(UIKeyCommand(input: "p",
                                      modifierFlags: [.command],
                                      action: #selector(previousSubjectButtonPressed(_:)),
                                      discoverabilityTitle: "Previous subject"))
    }
    return keyCommands
  }

  @objc func showAllInformation() {
    if !subjectDetailsView.isHidden {
      subjectDetailsView.showAllFields()
    }
  }

  @objc func playAudio() {
    if !subjectDetailsView.isHidden {
      subjectDetailsView.playAudio()
    }
  }
}
