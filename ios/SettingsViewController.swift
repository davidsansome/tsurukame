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

private enum SettingsSidebarCategory: Hashable {
  case appearance
  case lessons
  case reviews
  case subjectDetails
  case developer
  case credits
}

class SettingsViewController: SettingsTableViewController, TKMViewController {
  private var services: TKMServices!
  private let nd = NotificationDispatcher()
  private var model: TableModel?
  private var versionIndexPath: IndexPath?
  private var notificationHandler: ((Bool) -> Void)?
  private var selectedCategory: SettingsSidebarCategory? = .appearance
  var onSelectDetail: ((UIViewController) -> Void)?

  func setup(services: TKMServices) {
    self.services = services
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    let refreshIfVisible: (Notification) -> Void = { [weak self] _ in
      guard let self = self, self.services?.localCachingClient != nil,
            self.view.window != nil else { return }
      self.rerender()
    }
    nd.add(name: .lccUserInfoChanged, using: refreshIfVisible)
    nd.add(name: .lccSRSCategoryCountsChanged, using: refreshIfVisible)
    nd.add(name: .userAvatarChanged, using: refreshIfVisible)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    configureSidebarTableLayoutIfNeeded()
  }

  private func configureSidebarTableLayoutIfNeeded() {
    guard onSelectDetail != nil else { return }
    if tableView.cellLayoutMarginsFollowReadableWidth {
      tableView.cellLayoutMarginsFollowReadableWidth = false
    }
    let targetMargins = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
    if tableView.directionalLayoutMargins != targetMargins {
      tableView.directionalLayoutMargins = targetMargins
    }
    if tableView.separatorStyle != .none {
      tableView.separatorStyle = .none
    }
    if #available(iOS 15.0, *), tableView.sectionHeaderTopPadding != 12 {
      tableView.sectionHeaderTopPadding = 12
    }
  }

  func refreshSidebarSelection() {
    guard isViewLoaded, onSelectDetail != nil else { return }
    rerender()
  }

  private func selectSidebarCategory(_ category: SettingsSidebarCategory,
                                     detailVC: UIViewController) {
    guard category != selectedCategory || splitViewController?.isCollapsed == true else {
      return
    }
    selectedCategory = category
    rerender()
    onSelectDetail?(detailVC)
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView, delegate: self)

    let user = services.localCachingClient.getUserInfo()
    let hasUser = user != nil
    if let user = user {
      let guruKanji = services.localCachingClient.guruKanjiCount
      model.addSection()
      model.add(SettingsAccountItem(username: user.username, level: Int(user.level),
                                    guruKanji: guruKanji,
                                    avatarImage: services.userAvatar.currentImage()) {
          [unowned self] in
          let vc = AvatarPickerViewController(avatarStore: self.services.userAvatar)
          if let onSelectDetail = self.onSelectDetail {
            self.selectedCategory = nil
            self.rerender()
            onSelectDetail(vc)
          } else {
            self.navigationController?.pushViewController(vc, animated: true)
          }
        })
    }

    if onSelectDetail != nil {
      // In split-view sidebar mode, render borderless rows matching the main window sidebar while
      // keeping the Orizuru paper card around the user's account section at the top.
      setCardSectionFilter { section in hasUser && section == 0 }
      let showSelection = splitViewController?.isCollapsed != true

      model.add(section: "Settings")
      model.add(SettingsSidebarRowItem(title: "Appearance & Notifications",
                                       systemImage: "paintbrush",
                                       isSelected: showSelection && selectedCategory ==
                                         .appearance) {
          [unowned self] in
          let vc = StoryboardScene.AppSettings.initialScene.instantiate()
          vc.avatarStore = self.services.userAvatar
          self.selectSidebarCategory(.appearance, detailVC: vc)
        })
      model.add(SettingsSidebarRowItem(title: "Lessons",
                                       systemImage: "book",
                                       isSelected: showSelection && selectedCategory == .lessons) {
          [unowned self] in
          self.selectSidebarCategory(.lessons,
                                     detailVC: StoryboardScene.LessonSettings.initialScene
                                       .instantiate())
        })
      model.add(SettingsSidebarRowItem(title: "Reviews",
                                       systemImage: "checkmark.circle",
                                       isSelected: showSelection && selectedCategory == .reviews) {
          [unowned self] in
          let vc = StoryboardScene.ReviewSettings.initialScene.instantiate()
          vc.setup(services: self.services)
          self.selectSidebarCategory(.reviews, detailVC: vc)
        })
      model.add(SettingsSidebarRowItem(title: "Radicals, Kanji & Vocab",
                                       systemImage: "character.book.closed",
                                       isSelected: showSelection && selectedCategory ==
                                         .subjectDetails) {
          [unowned self] in
          self.selectSidebarCategory(.subjectDetails,
                                     detailVC: StoryboardScene.SubjectDetailsSettings.initialScene
                                       .instantiate())
        })

      model.add(section: "Diagnostics")
      if let coreVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
        let version = "\(coreVersion).\(build)"
        versionIndexPath = model.add(SettingsSidebarRowItem(title: "Version",
                                                            systemImage: "info.circle",
                                                            trailingText: version,
                                                            isInteractive: false))
      }
      model.add(SettingsSidebarRowItem(title: "Developer options",
                                       systemImage: "hammer",
                                       isSelected: showSelection && selectedCategory ==
                                         .developer) {
          [unowned self] in
          self.selectSidebarCategory(.developer,
                                     detailVC: DeveloperOptionsViewController(services: self
                                       .services))
        })
      model.add(SettingsSidebarRowItem(title: "Credits",
                                       systemImage: "star",
                                       isSelected: showSelection && selectedCategory == .credits) {
          [unowned self] in
          self.selectSidebarCategory(.credits, detailVC: CreditsViewController())
        })

      model.addSection()
      model.add(SettingsSidebarRowItem(title: "Log out",
                                       systemImage: "rectangle.portrait.and.arrow.right",
                                       isDestructive: true) { [unowned self] in
          self.didTapLogOut()
        })
    } else {
      setCardSectionFilter(nil)

      model.add(section: "Settings")
      model.add(BasicModelItem(style: .default,
                               title: "Appearance & Notifications",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          self.perform(segue: StoryboardSegue.Settings.appSettings, sender: self)
        })
      model.add(BasicModelItem(style: .default,
                               title: "Lessons",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          self.perform(segue: StoryboardSegue.Settings.lessonSettings, sender: self)
        })
      model.add(BasicModelItem(style: .default,
                               title: "Reviews",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          self.perform(segue: StoryboardSegue.Settings.reviewSettings, sender: self)
        })
      model.add(BasicModelItem(style: .default,
                               title: "Radicals, Kanji & Vocabulary",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          self.perform(segue: StoryboardSegue.Settings.subjectDetailsSettings, sender: self)
        })

      model.add(section: "Diagnostics")
      if let coreVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
        let version = "\(coreVersion).\(build)"
        versionIndexPath = model
          .add(BasicModelItem(style: .value1, title: "Version", subtitle: version,
                              accessoryType: .none))
      }
      model.add(BasicModelItem(style: .default,
                               title: "Developer options",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          navigationController?
            .pushViewController(DeveloperOptionsViewController(services: services),
                                animated: true)
        })

      model.addSection()
      let logOutItem = BasicModelItem(style: .default,
                                      title: "Log out",
                                      subtitle: nil,
                                      accessoryType: .none) { [unowned self] in didTapLogOut() }
      logOutItem.textColor = TKMStyle.Color.accent
      model.add(logOutItem)

      model.addSection()
      model.add(BasicModelItem(style: .default,
                               title: "Credits",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          navigationController?.pushViewController(CreditsViewController(), animated: true)
        })
    }

    self.model = model
    styleRows(model)
    configureSidebarTableLayoutIfNeeded()
    model.reloadTable()
  }

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.Settings(segue) {
    case .appSettings:
      let vc = segue.destination as! AppSettingsViewController
      vc.avatarStore = services.userAvatar

    case .reviewSettings:
      let vc = segue.destination as! ReviewSettingsViewController
      vc.setup(services: services)

    default:
      break
    }
  }

  // MARK: - UITableViewController

  override func tableView(_: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
    indexPath == versionIndexPath
  }

  override func tableView(_: UITableView, canPerformAction action: Selector, forRowAt _: IndexPath,
                          withSender _: Any?) -> Bool {
    action == #selector(copy(_:))
  }

  override func tableView(_ tableView: UITableView, performAction action: Selector,
                          forRowAt indexPath: IndexPath, withSender _: Any?) {
    if action == #selector(copy(_:)) {
      let cell = tableView.cellForRow(at: indexPath)
      if let sidebarCell = cell as? SettingsSidebarRowCell {
        UIPasteboard.general.string = sidebarCell.$item?.trailingText
      } else {
        UIPasteboard.general.string = cell?.detailTextLabel?.text
      }
    }
  }

  // MARK: - Tap handlers

  private func didTapLogOut() {
    let c = UIAlertController(title: "Are you sure?", message: nil, preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Log out", style: .destructive, handler: { _ in
      NotificationCenter.default.post(name: .logout, object: self)
    }))
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    present(c, animated: true, completion: nil)
  }
}

// The user's avatar, name and level, at the top of the settings.
private class SettingsAccountItem: TableModelItem {
  let username: String
  let level: Int
  let guruKanji: Int
  let avatarImage: UIImage
  let tapHandler: (() -> Void)?

  init(username: String, level: Int, guruKanji: Int, avatarImage: UIImage,
       tapHandler: (() -> Void)? = nil) {
    self.username = username
    self.level = level
    self.guruKanji = guruKanji
    self.avatarImage = avatarImage
    self.tapHandler = tapHandler
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: SettingsAccountCell.self)
  }
}

private class SettingsAccountCell: TableModelCell {
  @TypedModelItem var item: SettingsAccountItem

  private let avatar = UIImageView(frame: CGRect(x: 0, y: 0, width: 52, height: 52))
  private let nameLabel = UILabel()
  private let detailLabel = UILabel()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .default
    accessoryType = .disclosureIndicator

    avatar.backgroundColor = TKMStyle.Color.grey80
    avatar.contentMode = .scaleAspectFill
    avatar.layer.cornerRadius = 26
    avatar.clipsToBounds = true

    nameLabel.font = UIFontMetrics(forTextStyle: .headline)
      .scaledFont(for: UIFont.systemFont(ofSize: 18, weight: .black))
    nameLabel.textColor = TKMStyle.Color.label
    detailLabel.font = UIFontMetrics(forTextStyle: .subheadline)
      .scaledFont(for: UIFont.systemFont(ofSize: 13))
    detailLabel.textColor = TKMStyle.Color.grey33
    detailLabel.numberOfLines = 0
    for label in [nameLabel, detailLabel] {
      label.adjustsFontForContentSizeCategory = true
    }

    let labels = UIStackView(arrangedSubviews: [nameLabel, detailLabel])
    labels.axis = .vertical
    labels.spacing = 2
    let row = UIStackView(arrangedSubviews: [avatar, labels])
    row.alignment = .center
    row.spacing = 14
    row.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(row)

    NSLayoutConstraint.activate([
      avatar.widthAnchor.constraint(equalToConstant: 52),
      avatar.heightAnchor.constraint(equalToConstant: 52),
      row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),
      row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
      row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    nameLabel.text = item.username
    detailLabel.text = userLevelSummaryText(level: item.level, guruKanji: item.guruKanji)
    avatar.image = item.avatarImage
    accessibilityIdentifier = "settings.account"
  }

  override func didSelect() {
    item.tapHandler?()
  }
}

// Borderless macOS/iPadOS sidebar row used when Settings is hosted inside
// SettingsSplitViewController (matches the main window sidebar's proportions and active pill).
private class SettingsSidebarRowItem: TableModelItem {
  let title: String
  let systemImage: String
  let trailingText: String?
  let isSelected: Bool
  let isDestructive: Bool
  let isInteractive: Bool
  let tapHandler: (() -> Void)?

  init(title: String, systemImage: String, trailingText: String? = nil,
       isSelected: Bool = false, isDestructive: Bool = false, isInteractive: Bool = true,
       tapHandler: (() -> Void)? = nil) {
    self.title = title
    self.systemImage = systemImage
    self.trailingText = trailingText
    self.isSelected = isSelected
    self.isDestructive = isDestructive
    self.isInteractive = isInteractive
    self.tapHandler = tapHandler
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: SettingsSidebarRowCell.self)
  }
}

private class SettingsSidebarRowCell: TableModelCell, UIPointerInteractionDelegate {
  @TypedModelItem var item: SettingsSidebarRowItem

  private let pillBackground = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let trailingLabel = UILabel()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    backgroundColor = .clear
    contentView.backgroundColor = .clear

    pillBackground.layer.cornerRadius = 10
    pillBackground.layer.cornerCurve = .continuous
    pillBackground.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(pillBackground)

    iconView.contentMode = .scaleAspectFit
    iconView.translatesAutoresizingMaskIntoConstraints = false

    titleLabel.font = UIFontMetrics(forTextStyle: .body)
      .scaledFont(for: UIFont.systemFont(ofSize: 14, weight: .medium))
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.numberOfLines = 0
    titleLabel.lineBreakMode = .byWordWrapping
    titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    trailingLabel.font = UIFontMetrics(forTextStyle: .footnote)
      .scaledFont(for: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    trailingLabel.adjustsFontForContentSizeCategory = true
    trailingLabel.textColor = TKMStyle.Color.grey33
    trailingLabel.setContentHuggingPriority(.required, for: .horizontal)
    trailingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, trailingLabel])
    stack.alignment = .center
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    pillBackground.addSubview(stack)

    NSLayoutConstraint.activate([
      pillBackground.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
      pillBackground.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
      pillBackground.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      pillBackground.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      pillBackground.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),

      iconView.widthAnchor.constraint(equalToConstant: 20),
      iconView.heightAnchor.constraint(equalToConstant: 20),

      stack.leadingAnchor.constraint(equalTo: pillBackground.leadingAnchor, constant: 10),
      stack.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -10),
      stack.topAnchor.constraint(equalTo: pillBackground.topAnchor, constant: 8),
      stack.bottomAnchor.constraint(equalTo: pillBackground.bottomAnchor, constant: -8),
    ])

    addInteraction(UIPointerInteraction(delegate: self))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    backgroundConfiguration = UIBackgroundConfiguration.clear()

    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    iconView.image = UIImage(systemName: item.systemImage, withConfiguration: symbolConfig)
    titleLabel.text = item.title
    trailingLabel.text = item.trailingText
    trailingLabel.isHidden = (item.trailingText == nil)
    trailingLabel.textColor = TKMStyle.Color.grey33

    if item.isSelected {
      pillBackground.backgroundColor = TKMStyle.Color.accent
      iconView.tintColor = .white
      titleLabel.textColor = .white
      trailingLabel.textColor = UIColor.white.withAlphaComponent(0.85)
    } else if item.isDestructive {
      pillBackground.backgroundColor = .clear
      iconView.tintColor = TKMStyle.Color.accent
      titleLabel.textColor = TKMStyle.Color.accent
    } else if !item.isInteractive {
      pillBackground.backgroundColor = .clear
      iconView.tintColor = TKMStyle.Color.grey33
      titleLabel.textColor = TKMStyle.Color.grey33
    } else {
      pillBackground.backgroundColor = .clear
      iconView.tintColor = TKMStyle.Color.accent
      titleLabel.textColor = TKMStyle.Color.label
    }

    isAccessibilityElement = true
    accessibilityLabel = item.trailingText.map { "\(item.title), \($0)" } ?? item.title
    accessibilityTraits = item.isInteractive
      ? (item.isSelected ? [.button, .selected] : .button)
      : .staticText
  }

  override func didSelect() {
    $item?.tapHandler?()
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    guard let item = $item, item.isInteractive else { return nil }
    return UIPointerStyle(effect: .highlight(UITargetedPreview(view: pillBackground)))
  }
}
