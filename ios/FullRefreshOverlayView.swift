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

import UIKit

private let kCardCornerRadius: CGFloat = 22
private let kCardPreferredWidth: CGFloat = 340
private let kProgressBarHeight: CGFloat = 6
private let kRotationAnimationKey = "tsurukame.fullRefresh.rotation"

private let kScrimColor = UIColor { traitCollection in
  if traitCollection.userInterfaceStyle == .dark {
    return UIColor(white: 0, alpha: 0.62)
  }
  return UIColor(red: 22.0 / 255.0, green: 21.0 / 255.0, blue: 18.0 / 255.0, alpha: 0.42)
}

class FullRefreshOverlayView: UIView {
  private let cardView = UIView()
  private let badgeView = UIView()
  private let badgeIconView = UIImageView()
  private let titleLabel = UILabel()
  private let progressTrackView = UIView()
  private let progressFillView = UIView()
  private let progressPercentLabel = UILabel()
  private let stagesContainerView = UIView()
  private let footerSeparatorView = UIView()
  private let footerLabel = UILabel()

  private let progressLock = NSLock()
  private var pendingFraction: Double?
  private var progressFillWidthConstraint: NSLayoutConstraint?
  private var progressKvoToken: NSKeyValueObservation?
  private var stageTracker: SyncStageTracker?
  private var stageRows: [SyncStageTracker.Stage: SyncStageRowView] = [:]
  private var displayedFraction: Double = 0
  private var displayedPercent: Int = -1
  private var isHiding = false

  convenience init(window: UIWindow,
                   progress: Progress? = nil,
                   stageTracker: SyncStageTracker? = nil) {
    self.init(progress: progress, stageTracker: stageTracker)
    translatesAutoresizingMaskIntoConstraints = false
    window.addSubview(self)
    NSLayoutConstraint.activate([
      topAnchor.constraint(equalTo: window.topAnchor),
      bottomAnchor.constraint(equalTo: window.bottomAnchor),
      leadingAnchor.constraint(equalTo: window.leadingAnchor),
      trailingAnchor.constraint(equalTo: window.trailingAnchor),
    ])

    // Fade in with a subtle card scale when animations are enabled.
    let animate = UIView.areAnimationsEnabled && !UIAccessibility.isReduceMotionEnabled
    alpha = 0
    if animate {
      cardView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
    }
    UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
      self.alpha = 1
      self.cardView.transform = .identity
    }
    UIAccessibility.post(notification: .announcement, argument: "Syncing with WaniKani")
  }

  init(progress: Progress? = nil, stageTracker: SyncStageTracker? = nil) {
    self.stageTracker = stageTracker
    super.init(frame: .zero)
    setupViews()
    updateColors()
    startBadgeRotationIfNeeded()
    bind(progress: progress, stageTracker: stageTracker)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    progressKvoToken?.invalidate()
    stageTracker?.clearObserver()
  }

  private func setupViews() {
    backgroundColor = kScrimColor
    accessibilityViewIsModal = true
    accessibilityIdentifier = "fullRefreshOverlay"

    // Centered Orizuru paper card.
    cardView.backgroundColor = TKMStyle.Color.cellBackground
    cardView.layer.cornerRadius = kCardCornerRadius
    cardView.layer.cornerCurve = .continuous
    cardView.layer.borderWidth = 1
    cardView.layer.shadowColor = UIColor.black.cgColor
    cardView.layer.shadowOpacity = 0.22
    cardView.layer.shadowRadius = 24
    cardView.layer.shadowOffset = CGSize(width: 0, height: 12)
    cardView.translatesAutoresizingMaskIntoConstraints = false
    cardView.accessibilityIdentifier = "fullRefreshCard"
    addSubview(cardView)

    // Vermilion circular sync icon badge.
    badgeView.layer.cornerRadius = 24
    badgeView.translatesAutoresizingMaskIntoConstraints = false

    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
    badgeIconView.image = UIImage(systemName: "arrow.triangle.2.circlepath",
                                  withConfiguration: symbolConfig)
    badgeIconView.tintColor = TKMStyle.Color.accent
    badgeIconView.contentMode = .center
    badgeIconView.translatesAutoresizingMaskIntoConstraints = false
    badgeView.addSubview(badgeIconView)

    // Title (no extra subtitle; the 3 detail rows below explain what is syncing).
    titleLabel.text = "Syncing with WaniKani"
    titleLabel.font = UIFont.systemFont(ofSize: 20, weight: .bold)
    titleLabel.textColor = TKMStyle.Color.label
    titleLabel.textAlignment = .center
    titleLabel.numberOfLines = 0
    titleLabel.accessibilityTraits = .header

    // Determinate progress bar + tabular percentage readout.
    progressTrackView.backgroundColor = TKMStyle.Color.grey80
    progressTrackView.layer.cornerRadius = kProgressBarHeight / 2
    progressTrackView.clipsToBounds = true
    progressTrackView.translatesAutoresizingMaskIntoConstraints = false

    progressFillView.backgroundColor = TKMStyle.Color.accent
    progressFillView.layer.cornerRadius = kProgressBarHeight / 2
    progressFillView.translatesAutoresizingMaskIntoConstraints = false
    progressTrackView.addSubview(progressFillView)

    progressPercentLabel.text = "0%"
    progressPercentLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
    progressPercentLabel.textColor = TKMStyle.Color.grey33
    progressPercentLabel.textAlignment = .right
    progressPercentLabel.setContentHuggingPriority(.required, for: .horizontal)
    progressPercentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    progressPercentLabel.accessibilityIdentifier = "fullRefreshProgressPercent"

    let progressRow = UIStackView(arrangedSubviews: [progressTrackView, progressPercentLabel])
    progressRow.axis = .horizontal
    progressRow.alignment = .center
    progressRow.spacing = 8
    progressRow.translatesAutoresizingMaskIntoConstraints = false

    // Recessed Orizuru container holding the 3 live sync stages.
    stagesContainerView.backgroundColor = TKMStyle.Color.background
    stagesContainerView.layer.cornerRadius = 14
    stagesContainerView.layer.cornerCurve = .continuous
    stagesContainerView.layer.borderWidth = 1
    stagesContainerView.clipsToBounds = true
    stagesContainerView.translatesAutoresizingMaskIntoConstraints = false

    let stagesStack = UIStackView()
    stagesStack.axis = .vertical
    stagesStack.spacing = 0
    stagesStack.translatesAutoresizingMaskIntoConstraints = false
    stagesContainerView.addSubview(stagesStack)

    let stageSpecs: [(SyncStageTracker.Stage, String, String)] = [
      (.pendingProgress, "Pending reviews", "Sending local progress"),
      (.subjects, "WaniKani subjects", "Radicals, kanji & vocab"),
      (.assignmentsAndStats, "Assignments & stats", "SRS stages & schedule"),
    ]
    for (index, spec) in stageSpecs.enumerated() {
      if index > 0 {
        let divider = UIView()
        divider.backgroundColor = TKMStyle.Color.separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        stagesStack.addArrangedSubview(divider)
      }
      let row = SyncStageRowView(title: spec.1, detail: spec.2)
      stageRows[spec.0] = row
      stagesStack.addArrangedSubview(row)
    }

    // Hairline separator + muted timing footer.
    footerSeparatorView.backgroundColor = TKMStyle.Color.separator
    footerSeparatorView.translatesAutoresizingMaskIntoConstraints = false

    footerLabel.text = "This usually takes 10–20 seconds."
    footerLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
    footerLabel.textColor = TKMStyle.Color.grey33
    footerLabel.textAlignment = .center
    footerLabel.numberOfLines = 0

    let badgeWrapper = UIView()
    badgeWrapper.translatesAutoresizingMaskIntoConstraints = false
    badgeWrapper.addSubview(badgeView)

    let contentStack = UIStackView(arrangedSubviews: [
      badgeWrapper,
      titleLabel,
      progressRow,
      stagesContainerView,
      footerSeparatorView,
      footerLabel,
    ])
    contentStack.axis = .vertical
    contentStack.alignment = .fill
    contentStack.spacing = 0
    contentStack.setCustomSpacing(14, after: badgeWrapper)
    contentStack.setCustomSpacing(18, after: titleLabel)
    contentStack.setCustomSpacing(16, after: progressRow)
    contentStack.setCustomSpacing(18, after: stagesContainerView)
    contentStack.setCustomSpacing(12, after: footerSeparatorView)
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    cardView.addSubview(contentStack)

    let preferredWidth = cardView.widthAnchor.constraint(equalToConstant: kCardPreferredWidth)
    preferredWidth.priority = .defaultHigh

    let initialFillWidth = progressFillView.widthAnchor
      .constraint(equalTo: progressTrackView.widthAnchor, multiplier: 0.0001)
    progressFillWidthConstraint = initialFillWidth

    NSLayoutConstraint.activate([
      cardView.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
      cardView.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
      cardView.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor,
                                        constant: 24),
      cardView.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor,
                                         constant: -24),
      cardView.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor,
                                    constant: 20),
      cardView.bottomAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor,
                                       constant: -20),
      preferredWidth,

      contentStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
      contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 22),
      contentStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -22),
      contentStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -20),

      badgeView.widthAnchor.constraint(equalToConstant: 48),
      badgeView.heightAnchor.constraint(equalToConstant: 48),
      badgeView.centerXAnchor.constraint(equalTo: badgeWrapper.centerXAnchor),
      badgeView.topAnchor.constraint(equalTo: badgeWrapper.topAnchor),
      badgeView.bottomAnchor.constraint(equalTo: badgeWrapper.bottomAnchor),

      badgeIconView.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
      badgeIconView.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),

      progressTrackView.heightAnchor.constraint(equalToConstant: kProgressBarHeight),
      progressFillView.leadingAnchor.constraint(equalTo: progressTrackView.leadingAnchor),
      progressFillView.topAnchor.constraint(equalTo: progressTrackView.topAnchor),
      progressFillView.bottomAnchor.constraint(equalTo: progressTrackView.bottomAnchor),
      initialFillWidth,

      progressPercentLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 34),

      stagesStack.topAnchor.constraint(equalTo: stagesContainerView.topAnchor),
      stagesStack.bottomAnchor.constraint(equalTo: stagesContainerView.bottomAnchor),
      stagesStack.leadingAnchor.constraint(equalTo: stagesContainerView.leadingAnchor),
      stagesStack.trailingAnchor.constraint(equalTo: stagesContainerView.trailingAnchor),

      footerSeparatorView.heightAnchor.constraint(equalToConstant: 1),
    ])
  }

  private func bind(progress: Progress?, stageTracker: SyncStageTracker?) {
    if let progress {
      progressKvoToken = progress.observe(\.fractionCompleted, options: [.initial, .new]) {
        [weak self] observed, _ in
        guard let self else { return }
        let fraction = observed.fractionCompleted
        if Thread.isMainThread {
          self.updateProgress(fraction: fraction)
        } else {
          self.progressLock.lock()
          let shouldSchedule = self.pendingFraction == nil
          self.pendingFraction = fraction
          self.progressLock.unlock()

          guard shouldSchedule else { return }
          DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.progressLock.lock()
            let latest = self.pendingFraction
            self.pendingFraction = nil
            self.progressLock.unlock()
            if let latest {
              self.updateProgress(fraction: latest)
            }
          }
        }
      }
    }

    if let stageTracker {
      stageTracker.observe { [weak self] states in
        self?.applyStageStates(states)
      }
    }
  }

  private func updateProgress(fraction: Double) {
    guard !isHiding else { return }
    let clamped = min(max(fraction, 0), 1)
    // Keep progress monotonic so child-progress unit adjustments don't visually jump backward.
    let monotonic = max(displayedFraction, clamped)
    let percent = Int((monotonic * 100).rounded())
    let reachedFullCompletion = monotonic == 1 && displayedFraction < 1
    guard percent != displayedPercent || reachedFullCompletion else { return }

    displayedFraction = monotonic
    displayedPercent = percent
    progressPercentLabel.text = "\(percent)%"

    progressFillWidthConstraint?.isActive = false
    let multiplier = max(CGFloat(monotonic), 0.0001)
    let updatedConstraint = progressFillView.widthAnchor
      .constraint(equalTo: progressTrackView.widthAnchor, multiplier: multiplier)
    updatedConstraint.isActive = true
    progressFillWidthConstraint = updatedConstraint

    if UIView.areAnimationsEnabled, window != nil {
      UIView.animate(withDuration: 0.18, delay: 0,
                     options: [.curveEaseOut, .beginFromCurrentState]) {
        self.progressTrackView.layoutIfNeeded()
      }
    } else {
      progressTrackView.layoutIfNeeded()
    }

    if percent >= 100 {
      badgeIconView.layer.removeAnimation(forKey: kRotationAnimationKey)
    }
  }

  private func applyStageStates(_ states: [SyncStageTracker.Stage: SyncStageTracker.State]) {
    for stage in SyncStageTracker.Stage.allCases {
      let state = states[stage] ?? .pending
      stageRows[stage]?.setState(state)
    }
  }

  private func startBadgeRotationIfNeeded() {
    guard UIView.areAnimationsEnabled, !UIAccessibility.isReduceMotionEnabled else { return }
    let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
    rotation.fromValue = 0
    rotation.toValue = CGFloat.pi * 2
    rotation.duration = 1.8
    rotation.repeatCount = .infinity
    rotation.isRemovedOnCompletion = false
    badgeIconView.layer.add(rotation, forKey: kRotationAnimationKey)
  }

  private func updateColors() {
    cardView.layer.borderColor = TKMStyle.Color.cardBorder
      .resolvedColor(with: traitCollection).cgColor
    stagesContainerView.layer.borderColor = TKMStyle.Color.separator
      .resolvedColor(with: traitCollection).cgColor
    badgeView.backgroundColor = TKMStyle.Color.accent
      .resolvedColor(with: traitCollection).withAlphaComponent(0.12)
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      updateColors()
    }
  }

  func hide() {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in
        self?.hide()
      }
      return
    }
    guard !isHiding else { return }
    isHiding = true

    progressKvoToken?.invalidate()
    progressKvoToken = nil
    stageTracker?.clearObserver()
    stageTracker = nil

    UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseIn]) {
      self.alpha = 0
    } completion: { _ in
      self.badgeIconView.layer.removeAnimation(forKey: kRotationAnimationKey)
      for row in self.stageRows.values {
        row.stopAnimations()
      }
      self.removeFromSuperview()
    }
  }
}

// MARK: - Stage Row

private final class SyncStageRowView: UIView {
  private let indicatorContainer = UIView()
  private let checkmarkCircle = UIView()
  private let checkmarkImageView = UIImageView()
  private let spinnerRing = SpinnerRingView()
  private let pendingRing = PendingRingView()
  private let textStack = UIStackView()
  private let titleLabel = UILabel()
  private let detailLabel = UILabel()

  init(title: String, detail: String) {
    super.init(frame: .zero)
    setupViews(title: title, detail: detail)
    updateColors()
    setState(.pending)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupViews(title: String, detail: String) {
    isAccessibilityElement = true
    translatesAutoresizingMaskIntoConstraints = false

    indicatorContainer.translatesAutoresizingMaskIntoConstraints = false

    // Completed state: high-contrast filled circle with checkmark.
    checkmarkCircle.layer.cornerRadius = 11
    checkmarkCircle.translatesAutoresizingMaskIntoConstraints = false

    let checkConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
    checkmarkImageView.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
    checkmarkImageView.contentMode = .center
    checkmarkImageView.translatesAutoresizingMaskIntoConstraints = false
    checkmarkCircle.addSubview(checkmarkImageView)

    // In-progress state: vermilion spinner ring.
    spinnerRing.translatesAutoresizingMaskIntoConstraints = false

    // Pending state: subtle hollow ring.
    pendingRing.translatesAutoresizingMaskIntoConstraints = false

    for indicator in [checkmarkCircle, spinnerRing, pendingRing] {
      indicatorContainer.addSubview(indicator)
    }

    titleLabel.text = title
    titleLabel.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
    titleLabel.textColor = TKMStyle.Color.label
    titleLabel.numberOfLines = 0

    detailLabel.text = detail
    detailLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
    detailLabel.textColor = TKMStyle.Color.grey33
    detailLabel.numberOfLines = 0

    textStack.axis = .vertical
    textStack.spacing = 1
    textStack.addArrangedSubview(titleLabel)
    textStack.addArrangedSubview(detailLabel)
    textStack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(indicatorContainer)
    addSubview(textStack)

    NSLayoutConstraint.activate([
      indicatorContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      indicatorContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
      indicatorContainer.widthAnchor.constraint(equalToConstant: 22),
      indicatorContainer.heightAnchor.constraint(equalToConstant: 22),

      checkmarkCircle.topAnchor.constraint(equalTo: indicatorContainer.topAnchor),
      checkmarkCircle.bottomAnchor.constraint(equalTo: indicatorContainer.bottomAnchor),
      checkmarkCircle.leadingAnchor.constraint(equalTo: indicatorContainer.leadingAnchor),
      checkmarkCircle.trailingAnchor.constraint(equalTo: indicatorContainer.trailingAnchor),

      checkmarkImageView.centerXAnchor.constraint(equalTo: checkmarkCircle.centerXAnchor),
      checkmarkImageView.centerYAnchor.constraint(equalTo: checkmarkCircle.centerYAnchor),

      spinnerRing.topAnchor.constraint(equalTo: indicatorContainer.topAnchor),
      spinnerRing.bottomAnchor.constraint(equalTo: indicatorContainer.bottomAnchor),
      spinnerRing.leadingAnchor.constraint(equalTo: indicatorContainer.leadingAnchor),
      spinnerRing.trailingAnchor.constraint(equalTo: indicatorContainer.trailingAnchor),

      pendingRing.topAnchor.constraint(equalTo: indicatorContainer.topAnchor),
      pendingRing.bottomAnchor.constraint(equalTo: indicatorContainer.bottomAnchor),
      pendingRing.leadingAnchor.constraint(equalTo: indicatorContainer.leadingAnchor),
      pendingRing.trailingAnchor.constraint(equalTo: indicatorContainer.trailingAnchor),

      textStack.leadingAnchor.constraint(equalTo: indicatorContainer.trailingAnchor, constant: 12),
      textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      textStack.topAnchor.constraint(equalTo: topAnchor, constant: 11),
      textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
    ])
  }

  func setState(_ state: SyncStageTracker.State) {
    checkmarkCircle.isHidden = state != .completed
    spinnerRing.isHidden = state != .inProgress
    pendingRing.isHidden = state != .pending

    if state == .inProgress {
      spinnerRing.startAnimating()
    } else {
      spinnerRing.stopAnimating()
    }

    textStack.alpha = state == .pending ? 0.52 : 1.0

    let stateDescription: String
    switch state {
    case .pending:
      stateDescription = "waiting"
    case .inProgress:
      stateDescription = "in progress"
    case .completed:
      stateDescription = "done"
    }
    accessibilityLabel = "\(titleLabel.text ?? ""), \(detailLabel.text ?? ""), \(stateDescription)"
  }

  func stopAnimations() {
    spinnerRing.stopAnimating()
  }

  private func updateColors() {
    let isDark = traitCollection.userInterfaceStyle == .dark
    checkmarkCircle.backgroundColor = isDark ? TKMStyle.Color.onNight : TKMStyle.Color.night
    checkmarkImageView.tintColor = isDark ? TKMStyle.Color.night : TKMStyle.Color.onNight
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      updateColors()
    }
  }
}

// MARK: - Pending Ring

private final class PendingRingView: UIView {
  private let ringLayer = CAShapeLayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    ringLayer.fillColor = UIColor.clear.cgColor
    ringLayer.lineWidth = 1.5
    layer.addSublayer(ringLayer)
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let inset = ringLayer.lineWidth / 2
    ringLayer.frame = bounds
    ringLayer.path = UIBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset)).cgPath
  }

  private func updateColors() {
    ringLayer.strokeColor = TKMStyle.Color.grey66
      .resolvedColor(with: traitCollection).cgColor
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      updateColors()
    }
  }
}

// MARK: - Spinner Ring

private final class SpinnerRingView: UIView {
  private let trackLayer = CAShapeLayer()
  private let arcLayer = CAShapeLayer()
  private var isAnimating = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    trackLayer.fillColor = UIColor.clear.cgColor
    trackLayer.lineWidth = 2.2
    layer.addSublayer(trackLayer)

    arcLayer.fillColor = UIColor.clear.cgColor
    arcLayer.lineWidth = 2.2
    arcLayer.lineCap = .round
    arcLayer.strokeStart = 0
    arcLayer.strokeEnd = 0.32
    layer.addSublayer(arcLayer)

    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    let radius = max(min(bounds.width, bounds.height) / 2 - 1.5, 1)
    let circlePath = UIBezierPath(arcCenter: center,
                                  radius: radius,
                                  startAngle: -.pi / 2,
                                  endAngle: .pi * 1.5,
                                  clockwise: true).cgPath
    trackLayer.frame = bounds
    trackLayer.path = circlePath
    arcLayer.frame = bounds
    arcLayer.path = circlePath
  }

  func startAnimating() {
    guard !isAnimating else { return }
    isAnimating = true
    guard UIView.areAnimationsEnabled, !UIAccessibility.isReduceMotionEnabled else { return }
    let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
    rotation.fromValue = 0
    rotation.toValue = CGFloat.pi * 2
    rotation.duration = 0.9
    rotation.repeatCount = .infinity
    rotation.isRemovedOnCompletion = false
    arcLayer.add(rotation, forKey: kRotationAnimationKey)
  }

  func stopAnimating() {
    isAnimating = false
    arcLayer.removeAnimation(forKey: kRotationAnimationKey)
  }

  private func updateColors() {
    let accent = TKMStyle.Color.accent.resolvedColor(with: traitCollection)
    trackLayer.strokeColor = accent.withAlphaComponent(0.22).cgColor
    arcLayer.strokeColor = accent.cgColor
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      updateColors()
    }
  }
}
