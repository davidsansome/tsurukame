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

// Desktop / wide-screen layout metrics.
private let kMaxHeaderWidth: CGFloat = 720.0
private let kMaxAnswerWidth: CGFloat = 600.0
private let kMaxDesktopHeroHeight: CGFloat = 400.0
private let kDesktopHeroHeightRatio: CGFloat = 0.46
private let kShortcutHintBarHeight: CGFloat = 34.0
private let kShortcutHintBarBottomMargin: CGFloat = 12.0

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

private func getDots(stage: SRSStage,
                     traitCollection: UITraitCollection) -> NSAttributedString? {
  let palette = Settings.srsColorPalette
  func resolve(_ color: UIColor) -> UIColor {
    color.resolvedColor(with: traitCollection)
  }
  let apprenticeColor = resolve(TKMStyle.color(forSRSStageCategory: .apprentice, palette: palette))
  let guruColor = resolve(TKMStyle.color(forSRSStageCategory: .guru, palette: palette))
  let masterColor = resolve(TKMStyle.color(forSRSStageCategory: .master, palette: palette))
  let enlightenedColor = resolve(TKMStyle.color(forSRSStageCategory: .enlightened,
                                                palette: palette))
  let burnedColor = resolve(TKMStyle.color(forSRSStageCategory: .burned, palette: palette))

  var string: NSMutableAttributedString?
  switch stage {
  case .apprentice1:
    string = NSMutableAttributedString(string: "•◦◦◦",
                                       attributes: [.foregroundColor: apprenticeColor])
  case .apprentice2:
    string = NSMutableAttributedString(string: "••◦◦",
                                       attributes: [.foregroundColor: apprenticeColor])
  case .apprentice3:
    string = NSMutableAttributedString(string: "•••◦",
                                       attributes: [.foregroundColor: apprenticeColor])
  case .apprentice4:
    string = NSMutableAttributedString(string: "••••◦",
                                       attributes: [.foregroundColor: apprenticeColor])
    string?
      .addAttribute(.foregroundColor, value: guruColor, range: NSRange(location: 4, length: 1))
  case .guru1:
    string = NSMutableAttributedString(string: "•◦", attributes: [.foregroundColor: guruColor])
  case .guru2:
    string = NSMutableAttributedString(string: "••◦", attributes: [.foregroundColor: guruColor])
    string?
      .addAttribute(.foregroundColor, value: masterColor,
                    range: NSRange(location: 2, length: 1))
  case .master:
    string = NSMutableAttributedString(string: "•◦",
                                       attributes: [.foregroundColor: masterColor])
    string?
      .addAttribute(.foregroundColor, value: enlightenedColor,
                    range: NSRange(location: 1, length: 1))
  case .enlightened:
    string = NSMutableAttributedString(string: "•◦",
                                       attributes: [.foregroundColor: enlightenedColor])
    string?
      .addAttribute(.foregroundColor, value: burnedColor,
                    range: NSRange(location: 1, length: 1))
  case .burned:
    string = NSMutableAttributedString(string: "•", attributes: [.foregroundColor: burnedColor])
  default:
    string = nil
  }
  return string
}

private class AnimationContext {
  let subjectDetailsViewShown: Bool

  private var fadingLabels = [(UILabel, UILabel)]()

  init(subjectDetailsViewShown: Bool) {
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
  @objc optional func allowsAddingSynonyms(forReviewItem item: ReviewItem) -> Bool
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
  private var isSubjectDetailsShown = false

  private var isShowingWrongAnswer = false
  private var isRevealAnswerButtonShown = false

  private let previousSubjectArrow = UIImageView()

  private var previousSubject: TKMSubject?
  private var previousSubjectLabel: UILabel?

  private var isPracticeSession = false
  private let liveActivitySessionID = UUID()

  private var isAnkiModeActiveForCurrentTask: Bool {
    guard Settings.ankiMode else { return false }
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
  // Non-zero while an on-screen software keyboard is currently displayed.
  private var currentKeyboardInsetHeight: CGFloat = 0
  // Set while pre-positioning the answer field for a software keyboard that is about to reappear.
  private var pendingKeyboardReappear = false
  private var lastProgressFraction: CGFloat = 0

  private let shortcutHintContainer = UIView()
  private let shortcutHintLabel = UILabel()

  // Bounded rounded prompt bar aligned with the answer field, sitting behind `promptLabel` and
  // `levelLabel` while keeping `view.backgroundColor` in the system appearance.
  private let promptBarView = UIView()
  private var promptBarHeightConstraint: NSLayoutConstraint?

  private var isMacPlatform: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac
    #endif
  }

  private var isWideDesktopLayout: Bool {
    isMacPlatform ||
      (traitCollection.userInterfaceIdiom != .phone &&
        traitCollection.horizontalSizeClass == .regular)
  }

  private var hasHardwareKeyboard: Bool {
    isMacPlatform || GCKeyboard.coalesced != nil
  }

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
  private var previousSubjectCenterYConstraint: NSLayoutConstraint!
  private var previousSubjectBottomConstraint: NSLayoutConstraint!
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

  @IBOutlet private var answerFieldLeadingConstraint: NSLayoutConstraint!
  @IBOutlet private var answerFieldTrailingConstraint: NSLayoutConstraint!
  @IBOutlet private var answerFieldToBottomConstraint: NSLayoutConstraint!
  @IBOutlet private var answerFieldToSubjectDetailsViewConstraint: NSLayoutConstraint!
  @IBOutlet private var previousSubjectButtonWidthConstraint: NSLayoutConstraint!
  @IBOutlet private var previousSubjectButtonHeightConstraint: NSLayoutConstraint!
  @IBOutlet private var questionLabelLeadingConstraint: NSLayoutConstraint!
  @IBOutlet private var questionLabelTrailingConstraint: NSLayoutConstraint!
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
    setUpPromptBar()
    setUpShortcutHintBar()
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
    nd.add(name: .GCKeyboardDidConnect) { [weak self] _ in
      self?.updateShortcutHintBar()
      self?.view.setNeedsLayout()
    }
    nd.add(name: .GCKeyboardDidDisconnect) { [weak self] _ in
      self?.updateShortcutHintBar()
      self?.view.setNeedsLayout()
    }

    subjectDetailsView.setup(services: services, delegate: self)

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
    menuButton.isHidden = true
    menuButton.isUserInteractionEnabled = false
    menuButton.accessibilityElementsHidden = true

    makeHeaderButton(closeButton, symbol: "xmark", label: "End session")
    closeButton.accessibilityIdentifier = "reviewCloseButton"
    closeButton.addAction(UIAction { [unowned self] _ in
      self.delegate.tappedCloseButton?(reviewViewController: self, closeButton: self.closeButton)
    }, for: .touchUpInside)
    makeHeaderButton(settingsButton, symbol: "slider.horizontal.3", label: "Quick settings")
    settingsButton.accessibilityIdentifier = "reviewQuickSettingsButton"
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
    let headerWidth = header.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor,
                                                    constant: -32)
    headerWidth.priority = .defaultHigh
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
      header.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
      header.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                                      constant: 16),
      header.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                                       constant: -16),
      headerWidth,
      header.widthAnchor.constraint(lessThanOrEqualToConstant: kMaxHeaderWidth),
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

  private func setUpPromptBar() {
    promptBackground.backgroundColor = .clear
    promptBackground.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor]

    promptBarView.isUserInteractionEnabled = false
    promptBarView.layer.cornerRadius = 12
    promptBarView.layer.cornerCurve = .continuous
    promptBarView.translatesAutoresizingMaskIntoConstraints = false
    view.insertSubview(promptBarView, belowSubview: promptBackground)

    let barHeight = promptBarView.heightAnchor.constraint(equalToConstant: 32)
    promptBarHeightConstraint = barHeight

    // Keep the prompt text centered inside `promptBarView` even when the answer field shifts into
    // an asymmetric safe area (e.g. iPhone Duo outer display).
    var deactivatedPromptConstraints = 0
    for constraint in view.constraints {
      let involvesPrompt = (constraint.firstItem as? UIView) == promptLabel ||
        (constraint.secondItem as? UIView) == promptLabel
      let involvesRootOrGuide = (constraint.firstItem as? UIView) == view ||
        (constraint.secondItem as? UIView) == view ||
        (constraint.firstItem as? UILayoutGuide) == view.safeAreaLayoutGuide ||
        (constraint.secondItem as? UILayoutGuide) == view.safeAreaLayoutGuide
      if involvesPrompt, involvesRootOrGuide,
         constraint.firstAttribute == .leading || constraint.firstAttribute == .trailing ||
         constraint.secondAttribute == .leading || constraint.secondAttribute == .trailing {
        constraint.isActive = false
        deactivatedPromptConstraints += 1
      }
    }
    assert(deactivatedPromptConstraints == 2,
           "Expected to replace promptLabel's leading and trailing storyboard constraints")

    NSLayoutConstraint.activate([
      promptBarView.leadingAnchor.constraint(equalTo: answerField.leadingAnchor,
                                             constant: AnswerTextField.horizontalInset),
      promptBarView.trailingAnchor.constraint(equalTo: answerField.trailingAnchor,
                                              constant: -AnswerTextField.horizontalInset),
      promptBarView.centerYAnchor.constraint(equalTo: promptLabel.centerYAnchor),
      barHeight,
      promptLabel.leadingAnchor.constraint(equalTo: promptBarView.leadingAnchor),
      promptLabel.trailingAnchor.constraint(equalTo: promptBarView.trailingAnchor),
    ])

    // Keep the optional SRS dots inside the trailing edge of the bounded prompt bar.
    var deactivatedLevelConstraints = 0
    for constraint in promptBackground.constraints + view.constraints where
      (constraint.firstItem as? UIView) == levelLabel ||
      (constraint.secondItem as? UIView) == levelLabel {
      if constraint.firstAttribute == .trailing || constraint.secondAttribute == .trailing {
        constraint.isActive = false
        deactivatedLevelConstraints += 1
      }
    }
    assert(deactivatedLevelConstraints == 1,
           "Expected to replace levelLabel's trailing storyboard constraint")
    levelLabel.trailingAnchor.constraint(equalTo: promptBarView.trailingAnchor,
                                         constant: -12).isActive = true
  }

  private func setUpShortcutHintBar() {
    shortcutHintContainer.isUserInteractionEnabled = false
    shortcutHintContainer.layer.cornerRadius = kShortcutHintBarHeight / 2
    shortcutHintContainer.layer.cornerCurve = .continuous
    shortcutHintContainer.translatesAutoresizingMaskIntoConstraints = false

    shortcutHintLabel.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .medium)
    shortcutHintLabel.textAlignment = .center
    shortcutHintLabel.adjustsFontSizeToFitWidth = true
    shortcutHintLabel.minimumScaleFactor = 0.8
    shortcutHintLabel.translatesAutoresizingMaskIntoConstraints = false

    shortcutHintContainer.addSubview(shortcutHintLabel)
    view.addSubview(shortcutHintContainer)

    NSLayoutConstraint.activate([
      shortcutHintContainer.centerXAnchor
        .constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
      shortcutHintContainer.bottomAnchor
        .constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                    constant: -kShortcutHintBarBottomMargin),
      shortcutHintContainer.heightAnchor.constraint(equalToConstant: kShortcutHintBarHeight),
      shortcutHintContainer.leadingAnchor
        .constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      shortcutHintContainer.trailingAnchor
        .constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      shortcutHintLabel.leadingAnchor.constraint(equalTo: shortcutHintContainer.leadingAnchor,
                                                 constant: 14),
      shortcutHintLabel.trailingAnchor.constraint(equalTo: shortcutHintContainer.trailingAnchor,
                                                  constant: -14),
      shortcutHintLabel.centerYAnchor.constraint(equalTo: shortcutHintContainer.centerYAnchor),
    ])
    updateShortcutHintBar()
  }

  private func shouldShowShortcutHintBar() -> Bool {
    isWideDesktopLayout && hasHardwareKeyboard && currentKeyboardInsetHeight == 0
  }

  private func updateShortcutHintBar() {
    let visible = shouldShowShortcutHintBar()
    shortcutHintContainer.isHidden = !visible
    guard visible else { return }

    var hints: [String] = []
    if !subjectDetailsView.isHidden {
      hints.append("Return Next")
      hints.append("Space All Info")
      hints.append("J Audio")
      if let activeTask = session?.activeTask,
         delegate?.allowsCheats(forReviewItem: activeTask) == true {
        hints.append("⌘C Correct")
        hints.append("⌘A Ask Later")
      }
    } else if isShowingWrongAnswer {
      hints.append("Return Continue")
      if !revealAnswerButton.isHidden {
        hints.append("F Info")
      }
      hints.append("⌫ Retry")
    } else {
      if isAnkiModeActiveForCurrentTask {
        hints.append("Return Reveal")
      } else {
        hints.append("Return Submit")
      }
      if Settings.selectedFonts.count > 0 {
        hints.append("Tab Font")
      }
      if !previousSubjectButton.isHidden {
        hints.append("⌘P Previous")
      }
    }
    let newText = hints.joined(separator: "  ·  ")
    if shortcutHintLabel.text != newText {
      shortcutHintLabel.text = newText
    }

    shortcutHintLabel.textColor = TKMStyle.Color.grey33
    shortcutHintContainer.backgroundColor = TKMStyle.Color.cellBackground.withAlphaComponent(0.92)
  }

  private func desktopAnswerBottomInset() -> CGFloat {
    guard isWideDesktopLayout, currentKeyboardInsetHeight == 0, view.bounds.height > 0 else {
      return 0
    }
    let reservedBottom = view.safeAreaInsets.bottom + kShortcutHintBarHeight +
      kShortcutHintBarBottomMargin * 2
    let targetHeroHeight = min(view.bounds.height * kDesktopHeroHeightRatio, kMaxDesktopHeroHeight)
    let promptAndAnswerHeight = promptLabelHeightConstraint.constant +
      answerFieldHeightConstraint.constant
    return max(reservedBottom, view.bounds.height - targetHeroHeight - promptAndAnswerHeight)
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
    lastProgressFraction = fraction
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
      chips.centerXAnchor.constraint(equalTo: questionBackground.centerXAnchor),
      chips.bottomAnchor.constraint(equalTo: questionBackground.bottomAnchor,
                                    constant: -kChipsBottomMargin),
    ])

    // The previous subject pill sits in line with the chips, instead of a fixed distance above the
    // prompt. When all chips are hidden, pin its bottom directly to the same bottom margin so it
    // doesn't drop down to the collapsed stack view's center.
    for constraint in view.constraints where
      (constraint.secondItem as? UIView) == previousSubjectButton &&
      constraint.secondAttribute == .bottom {
      constraint.isActive = false
    }
    previousSubjectCenterYConstraint =
      previousSubjectButton.centerYAnchor.constraint(equalTo: chips.centerYAnchor)
    previousSubjectBottomConstraint =
      previousSubjectButton.bottomAnchor.constraint(equalTo: questionBackground.bottomAnchor,
                                                    constant: -kChipsBottomMargin)
    previousSubjectCenterYConstraint.isActive = true
  }

  private func updateChips() {
    guard let assignment = session.activeAssignment else { return }
    // Practice items have no level. The WaniKani level and SRS stage chips can be hidden in
    // settings to avoid biasing answers.
    levelChip.isHidden = !Settings.showWaniKaniLevelIndicator || assignment.level <= 0
    levelChip.text = "Level \(assignment.level)"
    srsChip.isHidden = Settings.srsLevelIndicatorStyle != .bubble
    srsChip.text = assignment.srsStage.description
    updateChipsInset(subjectDetailsShown: !subjectDetailsView.isHidden)
  }

  private func updateChipsInset(subjectDetailsShown: Bool) {
    let hasChips = !levelChip.isHidden || !srsChip.isHidden
    if hasChips {
      previousSubjectBottomConstraint.isActive = false
      previousSubjectCenterYConstraint.isActive = true
    } else {
      previousSubjectCenterYConstraint.isActive = false
      previousSubjectBottomConstraint.isActive = true
    }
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
        updatePromptAppearance(animated: false)
        updateLevelLabelDots(updateAlpha: false)
        updateAnswerFieldStyle()
        updateShortcutHintBar()
      }
      if previousTraitCollection.horizontalSizeClass != traitCollection.horizontalSizeClass {
        if currentKeyboardInsetHeight == 0, answerFieldToBottomConstraint.isActive {
          answerFieldToBottomConstraint.constant = desktopAnswerBottomInset()
        }
        updateHorizontalLayout(subjectDetailsShown: isSubjectDetailsShown)
        updateShortcutHintBar()
      }
      if previousTraitCollection.preferredContentSizeCategory != traitCollection
        .preferredContentSizeCategory {
        resizeViewsForFontSize()
      }
    }
  }

  private func updatePromptAppearance(animated: Bool) {
    guard let taskType = session?.activeTaskType else { return }
    let isReading = taskType == .reading
    let bgColor = (isReading ? TKMStyle.readingBarColor : TKMStyle.meaningBarColor)
      .resolvedColor(with: traitCollection)
    let borderColor = isReading ? UIColor.clear.cgColor :
      TKMStyle.meaningBarBorderColor.resolvedColor(with: traitCollection).cgColor
    let borderWidth: CGFloat = isReading ? 0 : 1
    let textColor = (isReading ? kReadingTextColor : kMeaningTextColor)
      .resolvedColor(with: traitCollection)

    let apply = {
      self.promptBarView.backgroundColor = bgColor
      self.promptBarView.layer.borderWidth = borderWidth
      self.promptBarView.layer.borderColor = borderColor
      self.promptLabel.textColor = textColor
    }
    if animated {
      UIView.animate(withDuration: animationDuration, animations: apply)
    } else {
      apply()
    }
  }

  private func updateLevelLabelDots(updateAlpha: Bool) {
    guard let session = session, let assignment = session.activeAssignment else { return }
    if updateAlpha {
      levelLabel.alpha = Settings.srsLevelIndicatorStyle == .dots ? 1 : 0
    }
    if Settings.srsLevelIndicatorStyle != .none {
      // The reading bar inverts polarity against the page, so resolve the dot palette for the
      // bar's contrast surface rather than the page's.
      let isReading = session.activeTaskType == .reading
      let isDark = traitCollection.userInterfaceStyle == .dark
      let dotStyle: UIUserInterfaceStyle = isReading ? (isDark ? .light : .dark) :
        traitCollection.userInterfaceStyle
      levelLabel.attributedText = getDots(stage: assignment.srsStage,
                                          traitCollection: UITraitCollection(userInterfaceStyle: dotStyle))
    } else {
      levelLabel.attributedText = nil
    }
  }

  private func updateAnswerFieldStyle() {
    guard let session = session,
          let taskType = session.activeTaskType,
          let assignment = session.activeAssignment else { return }
    let isReading = taskType == .reading
    let isDark = traitCollection.userInterfaceStyle == .dark
    let hasLeadingButton = isSubjectDetailsShown || isShowingWrongAnswer ||
      isRevealAnswerButtonShown
    let isCombinedAnki = assignment.subjectType != .radical &&
      isAnkiModeActiveForCurrentTask && Settings.ankiModeCombineReadingMeaning
    let showLeadingBadge = isReading && !isCombinedAnki && !hasLeadingButton
    answerField.scriptBadgeText = showLeadingBadge ?
      (kanaInput.alphabet == .katakana ? "ア" : "あ") : nil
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
      .scaledValue(for: 46.0)
    promptBarHeightConstraint?.constant = UIFontMetrics(forTextStyle: .subheadline)
      .scaledValue(for: 32.0)
    answerFieldHeightConstraint.constant =
      UIFontMetrics(forTextStyle: .title2).scaledValue(for: 64.0)
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    updateHorizontalLayout(subjectDetailsShown: isSubjectDetailsShown)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()

    updateHorizontalLayout(subjectDetailsShown: isSubjectDetailsShown)

    // Fix the extra inset at the top of the subject details view. This isn't necessary after iOS
    // 15.
    if #available(iOS 15.0, *) {} else {
      subjectDetailsView
        .contentInset = UIEdgeInsets(top: -view.safeAreaInsets.top, left: 0, bottom: 0,
                                     right: 0)
    }

    if isWideDesktopLayout, currentKeyboardInsetHeight == 0, !pendingKeyboardReappear,
       answerFieldToBottomConstraint.isActive {
      let targetInset = desktopAnswerBottomInset()
      if abs(answerFieldToBottomConstraint.constant - targetInset) > 0.5 {
        answerFieldToBottomConstraint.constant = targetInset
      }
    }

    let expectedFillWidth = headerTrack.bounds.width * lastProgressFraction
    if abs(headerFillWidth.constant - expectedFillWidth) > 0.5 {
      headerFillWidth.constant = expectedFillWidth
    }

    updateShortcutHintBar()

    if currentKeyboardInsetHeight == 0 {
      let detailsBottomInset: CGFloat = shouldShowShortcutHintBar() ?
        (kShortcutHintBarHeight + kShortcutHintBarBottomMargin * 2) : 0
      if abs(subjectDetailsView.contentInset.bottom - detailsBottomInset) > 0.5 {
        var inset = subjectDetailsView.contentInset
        inset.bottom = detailsBottomInset
        subjectDetailsView.contentInset = inset
      }
    }
  }

  // Keeps the question label physically centred while clearing any side status bar symmetrically,
  // caps the answer bar width on Mac/iPad desktop layouts, and on phones only insets the answer bar
  // into an asymmetric side safe area (like iPhone Duo's top-right status bar) when the subject
  // details view is shown and pulls the bar up beside it.
  private func updateHorizontalLayout(subjectDetailsShown: Bool) {
    let safeArea = view.safeAreaInsets
    let symmetricSafeInset = max(safeArea.left, safeArea.right)

    if questionLabelLeadingConstraint.constant != symmetricSafeInset {
      questionLabelLeadingConstraint.constant = symmetricSafeInset
    }
    if questionLabelTrailingConstraint.constant != symmetricSafeInset {
      questionLabelTrailingConstraint.constant = symmetricSafeInset
    }

    let isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    let safeLeading = isRTL ? safeArea.right : safeArea.left
    let safeTrailing = isRTL ? safeArea.left : safeArea.right

    let answerLeading: CGFloat
    let answerTrailing: CGFloat
    if isWideDesktopLayout {
      // On Mac and regular-width iPad, center the answer bar at up to kMaxAnswerWidth while
      // respecting horizontal safe area insets.
      let maxInset = floor(max(0, view.bounds.width - kMaxAnswerWidth) / 2)
      answerLeading = max(safeLeading, maxInset)
      answerTrailing = max(safeTrailing, maxInset)
    } else if subjectDetailsShown {
      // Align the rounded answer box with the inset-grouped cards directly below it, while
      // guaranteeing it stays clear of any horizontal safe area inset.
      let cardMargins = subjectDetailsView.readableHorizontalMargins(forWidth: view.bounds.width,
                                                                     safeAreaInsets: safeArea)
      let cardLeading = max(cardMargins.leading, safeLeading)
      let cardTrailing = max(cardMargins.trailing, safeTrailing)
      answerLeading = max(0, cardLeading - AnswerTextField.horizontalInset)
      answerTrailing = max(0, cardTrailing - AnswerTextField.horizontalInset)
    } else if safeLeading != safeTrailing {
      // Asymmetric horizontal safe area (iPhone Duo outer & inner): while typing, the answer bar
      // sits below the top-right status bar pill, so keep it full-width and centred with the
      // keyboard.
      answerLeading = 0
      answerTrailing = 0
    } else {
      // Symmetric horizontal safe area (standard portrait or landscape notched iPhone): respect
      // safeAreaInsets so the bar stays centred and clear of any side notch / Dynamic Island.
      answerLeading = safeLeading
      answerTrailing = safeTrailing
    }

    if answerFieldLeadingConstraint.constant != answerLeading {
      answerFieldLeadingConstraint.constant = answerLeading
    }
    if answerFieldTrailingConstraint.constant != answerTrailing {
      answerFieldTrailingConstraint.constant = answerTrailing
    }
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
    currentKeyboardInsetHeight = 0
    pendingKeyboardReappear = false
    let detailsBottomInset: CGFloat = shouldShowShortcutHintBar() ?
      (kShortcutHintBarHeight + kShortcutHintBarBottomMargin * 2) : 0
    subjectDetailsView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: detailsBottomInset,
                                                   right: 0)
    answerFieldToBottomConstraint.constant = desktopAnswerBottomInset()
    keyboardNudge = 0
    updateQuestionLabelBottom()
    previousKeyboardInsetHeight = nil
    updateShortcutHintBar()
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

    // On iPad with a hardware keyboard, iPadOS still reports a small shortcut bar (~55pt).
    // Treat that as no full software keyboard so desktop layout and hints stay active.
    let isFullSoftwareKeyboard = insetHeight > (hasHardwareKeyboard ? 100 : 0)
    currentKeyboardInsetHeight = isFullSoftwareKeyboard ? insetHeight : 0
    pendingKeyboardReappear = false
    let effectiveInset = isFullSoftwareKeyboard ? insetHeight :
      max(insetHeight, desktopAnswerBottomInset())
    answerFieldToBottomConstraint.constant = effectiveInset
    if isFullSoftwareKeyboard {
      lastShownKeyboardInsetHeight = insetHeight
    }
    updateShortcutHintBar()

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
    subjectDetailsViewInset.bottom = insetHeight > 0 ? insetHeight :
      (shouldShowShortcutHintBar() ? (kShortcutHintBarHeight + kShortcutHintBarBottomMargin * 2) :
        0)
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
        taskTypePlaceholder = "Your Response"
        if isAnkiModeActiveForCurrentTask {
          taskTypePlaceholder = "Show answer"
        }
      case .reading:
        kanaInput.enabled = true
        taskTypePrompt = "Reading"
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
      updatePromptAppearance(animated: true)

      // Accessibility.
      successRateLabel.accessibilityLabel = session.successRateText + " correct so far"
      doneLabel.accessibilityLabel = doneText + " done"
      queueLabel.accessibilityLabel = queueText + " remaining"
      questionLabel.accessibilityLabel = "Japanese " + subjectTypePrompt + ". Question"
      levelLabel.accessibilityLabel = "srs level \(session.activeAssignment.srsStage)"

      if let firstReading = session.activeSubject.primaryReadings.first {
        kanaInput.alphabet = (firstReading.hasType && firstReading.type == .onyomi &&
          Settings.useKatakanaForOnyomi) ? .katakana : .hiragana
      } else {
        kanaInput.alphabet = .hiragana
      }

      answerField.text = nil
      answerField.textColor = TKMStyle.Color.label
      answerField.backgroundColor = .clear
      // `kanaInput.alphabet` must be set above so the leading "あ"/"ア" badge matches the script.
      updateAnswerFieldStyle()
      answerField.placeholder = taskTypePlaceholder

      answerField.useJapaneseKeyboard = Settings
        .autoSwitchKeyboard && session.activeTaskType == .reading

      // The SRS dots are only visible in the dots style, but they're set in the bubble style too
      // because the level-up animation explodes them.
      updateLevelLabelDots(updateAlpha: true)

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
    let allowsCheats = delegate.allowsCheats(forReviewItem: session.activeTask)
    let allowsAddingSynonyms = delegate
      .allowsAddingSynonyms?(forReviewItem: session.activeTask) ?? allowsCheats
    let canAddSynonym = allowsAddingSynonyms && session.activeTaskType == .meaning &&
      !(answerField.text ?? "").isEmpty
    let showAddSynonymButton = shown && !isAnkiModeActiveForCurrentTask &&
      (allowsCheats || canAddSynonym)

    if shown {
      subjectDetailsView.isHidden = false
      if showAddSynonymButton {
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
    let context = AnimationContext(subjectDetailsViewShown: shown)
    if let setupContextFunc = setupContextFunc {
      setupContextFunc(context)
    }

    isAnimatingSubjectDetailsView = true
    isSubjectDetailsShown = shown

    UIView.beginAnimations(nil, context: Unmanaged.passRetained(context).toOpaque())
    UIView.setAnimationDelegate(self)
    UIView.setAnimationDidStop(#selector(animationDidStop(animationID:finished:context:)))
    UIView.setAnimationDuration(animationDuration)
    UIView.setAnimationCurve(animationCurve)
    UIView.setAnimationBeginsFromCurrentState(false)

    // Constraints.
    answerFieldToBottomConstraint.isActive = !shown
    updateHorizontalLayout(subjectDetailsShown: shown)
    if shown {
      keyboardNudge = 0
      pendingKeyboardReappear = false
    } else if updateFirstResponder, !isAnkiModeActiveForCurrentTask, !answerField.isFirstResponder,
              !hasHardwareKeyboard,
              let keyboardInsetHeight = lastShownKeyboardInsetHeight, keyboardInsetHeight > 0 {
      // The keyboard is about to reappear, but keyboardWillShow arrives after this layout pass.
      // Without this the answer field would animate towards the bottom of the screen, then the
      // keyboard's own animation would be added on top, making the question overshoot and
      // bounce back up.  Move it straight to where the keyboard will put it instead.
      pendingKeyboardReappear = true
      answerFieldToBottomConstraint.constant = keyboardInsetHeight
    } else if currentKeyboardInsetHeight == 0 {
      pendingKeyboardReappear = false
      answerFieldToBottomConstraint.constant = desktopAnswerBottomInset()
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
    if showAddSynonymButton {
      addSynonymButton.alpha = 1.0
    } else if !shown {
      addSynonymButton.alpha = 0.0
    }
    isRevealAnswerButtonShown = false
    revealAnswerButton.alpha = 0.0
    previousSubjectLabel?.alpha = shown ? 0.0 : 1.0
    previousSubjectButton.alpha = shown ? 0.0 : 1.0

    // Change the foreground color of the answer field.
    answerField.textColor = shown ? TKMStyle.Color.accent : TKMStyle.Color.label

    // Scroll to the top.
    subjectDetailsView
      .setContentOffset(CGPoint(x: 0, y: -subjectDetailsView.contentInset.top), animated: false)

    UIView.commitAnimations()
    updateAnswerFieldStyle()
    updateShortcutHintBar()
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
      addSynonymButton.isHidden = true
    }

    // This makes sure taps are still processed and not ignored, even when the closing animation
    // after a button press was not completed
    if isAnkiModeActiveForCurrentTask, ankiModeCachedSubmit { submit() }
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
          if v is UIControl || v.gestureRecognizers?.isEmpty == false {
            return
          }
          current = v.superview
        }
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

  func settingsButtonCenterY(in targetView: UIView) -> CGFloat {
    guard let superview = settingsButton.superview else { return 0 }
    return superview.convert(settingsButton.center, to: targetView).y
  }

  @IBAction func menuButtonPressed(_: Any) {
    delegate.tappedMenuButton?(reviewViewController: self, menuButton: settingsButton)
  }

  func quickSettingsChanged() {
    waves.isHidden = !Settings.showWavesBackground
    if subjectDetailsView.isHidden {
      updateViewForCurrentTask(updateFirstResponder: false)
    } else {
      updateChips()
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
    updateAnswerFieldStyle()
    updateShortcutHintBar()
    answerField.becomeFirstResponder()
  }

  private func unlockAnswerField() {
    isShowingWrongAnswer = false
    answerField.tintColor = nil
  }

  #if DEBUG
    func submitAnswerForTesting(_ text: String) {
      answerField.text = text
      submit()
    }
  #endif

  func submit() {
    if isAnkiModeActiveForCurrentTask {
      ankiModeCachedSubmit = false
      // Mark the answer incorrect to show the details. This can still be overriden.
      let answersRevealed = !subjectDetailsView.isHidden
      if !answersRevealed { markAnswer(.Incorrect) }
      if Settings.showAnswerImmediately || answersRevealed { addSynonymButtonPressed(true) }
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
                             avoidViews: [chips, previousSubjectButton, promptBarView],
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
      isRevealAnswerButtonShown = true
      revealAnswerButton.isHidden = false
      isShowingWrongAnswer = true
      answerField.tintColor = .clear
      updateAnswerFieldStyle()
      updateShortcutHintBar()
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
    let allowsCheats = delegate.allowsCheats(forReviewItem: session.activeTask)
    let allowsAddingSynonyms = delegate
      .allowsAddingSynonyms?(forReviewItem: session.activeTask) ?? allowsCheats
    var actions: [BottomSheetAction] = []

    if allowsCheats || isAnkiModeActiveForCurrentTask {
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
    }

    if allowsAddingSynonyms, session.activeTaskType == .meaning,
       !isAnkiModeActiveForCurrentTask, !(answerField.text ?? "").isEmpty {
      actions.append(BottomSheetAction(title: "Add synonym") { [weak self] in
        self?.addSynonym()
      })
    }

    let showCheatWarning = allowsCheats && !isAnkiModeActiveForCurrentTask
    let dialogTitle = showCheatWarning ? "Ignore incorrect answer?" : nil
    let dialogMessage = showCheatWarning ?
      "Don't cheat!  Only use this if you promise you knew the correct answer." : nil

    // Use custom bottom sheet on iPhone, standard action sheet popover on iPad / Mac
    if traitCollection.userInterfaceIdiom == .pad || isWideDesktopLayout {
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
      let clearWrongAnswer = UIKeyCommand(input: "\u{8}",
                                          modifierFlags: [],
                                          action: #selector(backspaceKeyPressed),
                                          discoverabilityTitle: "Clear wrong answer")
      // The answer field keeps focus here, and a focused text field gets keys before key commands.
      clearWrongAnswer.wantsPriorityOverSystemBehavior = true
      keyCommands.append(clearWrongAnswer)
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
        let revealAnswer = UIKeyCommand(input: "f",
                                        modifierFlags: [],
                                        action: #selector(revealAnswerButtonPressed),
                                        discoverabilityTitle: "Reveal answer")
        // Needs priority for the same reason as backspace above.
        revealAnswer.wantsPriorityOverSystemBehavior = true
        keyCommands.append(revealAnswer)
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
