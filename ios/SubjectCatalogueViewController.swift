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
import UIKit
import WaniKaniAPI

enum SubjectCatalogueHelpers {
  static var isRunningOnMac: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac
    #endif
  }

  static func wanikaniURL(for subject: TKMSubject) -> URL? {
    if !subject.documentURL.isEmpty, let url = URL(string: subject.documentURL) {
      return url
    }
    let section: String
    switch subject.subjectType {
    case .radical: section = "radicals"
    case .kanji: section = "kanji"
    case .vocabulary: section = "vocabulary"
    default: return nil
    }
    let slug = subject.slug.isEmpty ? subject.japanese : subject.slug
    let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
    guard let encoded = slug.addingPercentEncoding(withAllowedCharacters: allowed) else {
      return nil
    }
    return URL(string: "https://www.wanikani.com/\(section)/\(encoded)")
  }

  static func contextMenuConfiguration(for subject: TKMSubject,
                                       identifier: NSCopying? = nil,
                                       openDetails: (() -> Void)? = nil)
    -> UIContextMenuConfiguration {
    UIContextMenuConfiguration(identifier: identifier, previewProvider: nil) { _ in
      var actions = [UIAction]()
      if let openDetails = openDetails {
        actions.append(UIAction(title: "Open Details",
                                image: UIImage(systemName: "info.circle")) { _ in
            openDetails()
          })
      }
      if !subject.japanese.isEmpty {
        actions.append(UIAction(title: "Copy Japanese",
                                image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = subject.japanese
          })
      }
      let primaryMeaning = subject.primaryMeaning
      if !primaryMeaning.isEmpty {
        actions.append(UIAction(title: "Copy Meaning",
                                image: UIImage(systemName: "text.quote")) { _ in
            UIPasteboard.general.string = primaryMeaning
          })
      }
      if let url = wanikaniURL(for: subject) {
        actions.append(UIAction(title: "Open on WaniKani.com",
                                image: UIImage(systemName: "safari")) { _ in
            UIApplication.shared.open(url)
          })
      }
      let title = subject.japanese.isEmpty ? primaryMeaning : subject.japanese
      return UIMenu(title: title, children: actions)
    }
  }
}

// High-contrast pill control for the "Show answers" navigation bar button. Uses explicit UILabel
// and UIImageView colors instead of UIButton.Configuration.filled() so Mac Catalyst's navigation
// bar tinting never overrides the foreground to white on a pale cream background.
final class ShowAnswersPillControl: UIControl, UIPointerInteractionDelegate {
  var isOn: Bool {
    didSet { updateAppearance() }
  }

  var onChange: ((Bool) -> Void)?

  private let iconView = UIImageView()
  private let titleLabel = UILabel()

  init(isOn: Bool) {
    self.isOn = isOn
    super.init(frame: .zero)
    isAccessibilityElement = true
    accessibilityLabel = "Show answers"
    layer.cornerRadius = 16
    layer.cornerCurve = .continuous

    iconView.contentMode = .scaleAspectFit
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

    titleLabel.text = "Show answers"
    titleLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)
    titleLabel.setContentHuggingPriority(.required, for: .horizontal)
    titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)

    NSLayoutConstraint.activate([
      heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
    ])

    addAction(UIAction { [weak self] _ in
      guard let self = self else { return }
      self.isOn.toggle()
      self.onChange?(self.isOn)
    }, for: .touchUpInside)

    addInteraction(UIPointerInteraction(delegate: self))
    updateAppearance()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { alpha = isHighlighted ? 0.72 : 1.0 }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateAppearance()
  }

  private func updateAppearance() {
    let foreground = isOn ? TKMStyle.Color.background : TKMStyle.Color.label
    let background = isOn ? TKMStyle.Color.label : TKMStyle.Color.cellBackground
    backgroundColor = background
    layer.borderWidth = isOn ? 0 : 1
    layer.borderColor = TKMStyle.Color.grey80.resolvedColor(with: traitCollection).cgColor

    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    iconView.image = UIImage(systemName: isOn ? "eye" : "eye.slash",
                             withConfiguration: symbolConfig)?.withRenderingMode(.alwaysTemplate)
    iconView.tintColor = foreground
    titleLabel.textColor = foreground
    accessibilityTraits = isOn ? [.button, .selected] : .button
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    UIPointerStyle(effect: .highlight(UITargetedPreview(view: self)))
  }
}

class SubjectCatalogueViewController: UIPageViewController, UIPageViewControllerDelegate,
  UIPageViewControllerDataSource {
  private var services: TKMServices!
  private var level: Int!
  private var answerButton: ShowAnswersPillControl!
  private var isTransitioning = false

  func setup(services: TKMServices, level: Int) {
    self.services = services
    self.level = level
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    delegate = self
    dataSource = self

    navigationItem.largeTitleDisplayMode = .always
    answerButton = ShowAnswersPillControl(isOn: Settings.subjectCatalogueViewShowAnswers)
    answerButton.onChange = { [unowned self] _ in self.answersChanged() }
    let answerItem = UIBarButtonItem(customView: answerButton)
    if #available(iOS 26.0, *) {
      // The pill draws its own background.
      answerItem.hidesSharedBackground = true
    }
    navigationItem.rightBarButtonItem = answerItem

    setViewControllers([createViewController(level: level)!], direction: .forward, animated: false,
                       completion: nil)
    updateNavigationItem()
  }

  override var canBecomeFirstResponder: Bool { true }

  override var keyCommands: [UIKeyCommand]? {
    let prevArrow = UIKeyCommand(input: UIKeyCommand.inputLeftArrow,
                                 modifierFlags: [],
                                 action: #selector(showPreviousLevel))
    prevArrow.discoverabilityTitle = "Previous level"
    prevArrow.wantsPriorityOverSystemBehavior = true

    let nextArrow = UIKeyCommand(input: UIKeyCommand.inputRightArrow,
                                 modifierFlags: [],
                                 action: #selector(showNextLevel))
    nextArrow.discoverabilityTitle = "Next level"
    nextArrow.wantsPriorityOverSystemBehavior = true

    let prevBracket = UIKeyCommand(input: "[",
                                   modifierFlags: [],
                                   action: #selector(showPreviousLevel))
    prevBracket.discoverabilityTitle = "Previous level"

    let nextBracket = UIKeyCommand(input: "]",
                                   modifierFlags: [],
                                   action: #selector(showNextLevel))
    nextBracket.discoverabilityTitle = "Next level"

    return [prevArrow, nextArrow, prevBracket, nextBracket]
  }

  @objc private func showPreviousLevel() {
    showLevel(level - 1)
  }

  @objc private func showNextLevel() {
    showLevel(level + 1)
  }

  private func updateNavigationItem() {
    guard let vc = viewControllers?.first as? SubjectsByLevelViewController else {
      return
    }
    level = vc.level
    navigationItem.title = vc.navigationItem.title
    // The table is in the nested page, so tell the navigation bar which one to follow when it's
    // scrolled.
    setContentScrollView(vc.tableView, for: .top)
  }

  private func answersChanged() {
    guard let vc = viewControllers?.first as? SubjectsByLevelViewController else {
      return
    }
    Settings.subjectCatalogueViewShowAnswers = showAnswers
    vc.setShowAnswers(showAnswers, animated: true)
  }

  var showAnswers: Bool {
    answerButton.isOn
  }

  // Moves to another level when the level's previous or next button is tapped.
  private func showLevel(_ newLevel: Int) {
    guard !isTransitioning, let vc = createViewController(level: newLevel) else {
      return
    }
    isTransitioning = true
    setViewControllers([vc], direction: newLevel < level ? .reverse : .forward, animated: true) {
      [weak self] _ in
      self?.isTransitioning = false
    }
    updateNavigationItem()
  }

  // MARK: - UIPageViewControllerDataSource

  func createViewController(level: Int) -> UIViewController? {
    if level < 1 || level > services.localCachingClient.maxLevelGrantedBySubscription {
      return nil
    }

    let vc = StoryboardScene.SubjectsByLevel.initialScene.instantiate()
    vc.setup(services: services, level: level, showAnswers: showAnswers)
    let maxLevel = services.localCachingClient.maxLevelGrantedBySubscription
    vc.hasPreviousLevel = level > 1
    vc.hasNextLevel = level < maxLevel
    vc.onChangeLevel = { [unowned self] in self.showLevel($0) }
    return vc
  }

  func pageViewController(_: UIPageViewController,
                          viewControllerAfter viewController: UIViewController)
    -> UIViewController? {
    guard let vc = viewController as? SubjectsByLevelViewController else {
      return nil
    }
    return createViewController(level: vc.level + 1)
  }

  func pageViewController(_: UIPageViewController,
                          viewControllerBefore viewController: UIViewController)
    -> UIViewController? {
    guard let vc = viewController as? SubjectsByLevelViewController else {
      return nil
    }
    return createViewController(level: vc.level - 1)
  }

  // MARK: - UIPageViewControllerDelegate

  func pageViewController(_: UIPageViewController, didFinishAnimating finished: Bool,
                          previousViewControllers _: [UIViewController],
                          transitionCompleted completed: Bool) {
    isTransitioning = false
    if !finished || !completed {
      return
    }
    updateNavigationItem()
  }

  func pageViewController(_: UIPageViewController,
                          willTransitionTo pendingViewControllers: [UIViewController]) {
    isTransitioning = true
    for vc in pendingViewControllers {
      if let vc = vc as? SubjectsByLevelViewController {
        vc.setShowAnswers(showAnswers, animated: false)
      }
    }
  }
}
