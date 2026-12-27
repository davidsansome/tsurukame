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

class AppSettingsViewController: SettingsTableViewController, TKMViewController {
  private var model: TableModel?
  private var notificationHandler: ((Bool) -> Void)?

  private let kFontSize: CGFloat = {
    let bodyFontDescriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
    return bodyFontDescriptor.pointSize
  }()

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    NotificationCenter.default.addObserver(self,
                                           selector: #selector(applicationDidBecomeActive(_:)),
                                           name: UIApplication.didBecomeActiveNotification,
                                           object: nil)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)

    model.add(section: "UI appearance")
    if #available(iOS 13.0, *) {
      model.add(BasicModelItem(style: .value1,
                               title: "Interface style",
                               subtitle: Settings.interfaceStyle.description,
                               accessoryType: .disclosureIndicator) {
          [unowned self] in
          self.didTapInterfaceStyle()
        })
    }
    model.add(BasicModelItem(style: .value1,
                             title: "SRS color palette",
                             subtitle: Settings.srsColorPalette.description,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in
        self.didTapSRSColorPalette()
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Wave pattern background",
                              subtitle: "Behind the subject in reviews, lessons and subject details",
                              on: Settings.showWavesBackground) { switchView in
        Settings.showWavesBackground = switchView.isOn
      })

    model.add(section: "Custom Gravatar email address")
    let gravatarItem =
      EditableTextModelItem(text: NSAttributedString(string: Settings.gravatarCustomEmail),
                            placeholderText: "Email address",
                            rightButtonImage: nil,
                            font: UIFont.systemFont(ofSize: kFontSize),
                            autoCapitalizationType: .none,
                            maximumNumberOfLines: 1)
    gravatarItem.becomeFirstResponderImmediately = false
    gravatarItem.textChangedCallback = { (text: String) in
      Settings.gravatarCustomEmail = text
    }
    model.add(gravatarItem)

    model.add(section: "Notifications")
    model.add(SwitchModelItem(style: .default,
                              title: "Notify for all available reviews",
                              subtitle: nil,
                              on: Settings.notificationsAllReviews,
                              switchHandler: allReviewsSwitchChanged))
    model.add(SwitchModelItem(style: .default,
                              title: "Badge the app icon",
                              subtitle: nil,
                              on: Settings.notificationsBadging,
                              switchHandler: badgingSwitchChanged))

    model.add(SwitchModelItem(style: .default,
                              title: "Play sound with notifications",
                              subtitle: nil,
                              on: Settings.notificationSounds,
                              switchHandler: soundSwitchChanged))

    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  private func didTapInterfaceStyle() {
    navigationController?.pushViewController(makeInterfaceStyleViewController(), animated: true)
  }

  private func didTapSRSColorPalette() {
    navigationController?.pushViewController(SRSColorPaletteViewController(), animated: true)
  }

  private func allReviewsSwitchChanged(_ switchView: UISwitch) {
    promptForNotifications(switchView: switchView) { granted in
      Settings.notificationsAllReviews = granted
    }
  }

  private func badgingSwitchChanged(_ switchView: UISwitch) {
    promptForNotifications(switchView: switchView) { granted in
      Settings.notificationsBadging = granted
    }
  }

  private func soundSwitchChanged(_ switchView: UISwitch) {
    promptForNotifications(switchView: switchView) { granted in
      Settings.notificationSounds = granted
    }
  }

  private func promptForNotifications(switchView: UISwitch,
                                      handler: @escaping (Bool) -> Void) {
    if notificationHandler != nil {
      return
    }
    if !switchView.isOn {
      handler(false)
      // Clear any existing badge
      UIApplication.shared.applicationIconBadgeNumber = 0
      return
    }

    switchView.setOn(false, animated: true)
    switchView.isEnabled = false

    notificationHandler = { granted in
      DispatchQueue.main.async {
        switchView.isEnabled = true
        switchView.setOn(granted, animated: true)
        handler(granted)
        self.notificationHandler = nil
      }
    }

    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral:
        self.notificationHandler?(true)
      case .notDetermined:
        center.requestAuthorization(options: [.badge, .alert, .sound]) { granted, _ in
          self.notificationHandler?(granted)
        }
      case .denied:
        DispatchQueue.main.async {
          UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!, options: [:],
                                    completionHandler: nil)
        }
      default:
        break
      }
    }
  }

  @objc private func applicationDidBecomeActive(_: NSNotification) {
    if notificationHandler == nil {
      return
    }
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      var granted = settings.authorizationStatus == .authorized
      if #available(iOS 12.0, *) {
        granted = granted || settings.authorizationStatus == .provisional
      }
      self.notificationHandler?(granted)
    }
  }
}

func makeInterfaceStyleChoiceList() -> SettingChoiceList<EnumSetting<InterfaceStyle>> {
  let list = SettingChoiceList(setting: Settings.$interfaceStyle, title: "Interface Style")
  list.addChoicesFromEnum()
  list.saveFn = { value, vc in vc.view.window?.setInterfaceStyle(value) }
  return list
}

func makeInterfaceStyleViewController() -> UIViewController {
  SettingChoiceListViewController(choiceList: makeInterfaceStyleChoiceList())
}

class SRSColorPaletteViewController: SettingsTableViewController, TKMViewController {
  private var model: MutableTableModel?

  var canSwipeToGoBack: Bool { true }

  init() {
    if #available(iOS 13.0, *) {
      super.init(style: .insetGrouped)
    } else {
      super.init(style: .grouped)
    }
    title = "SRS Color Palette"
    tableView.backgroundColor = TKMStyle.Color.background
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)
    model.add(section: nil,
              footer: "Colors used for Apprentice, Guru, Master, Enlightened and Burned stages " +
                "throughout the app.")

    let current = Settings.srsColorPalette
    let defaultPalette = Settings.$srsColorPalette.defaultValue
    for palette in SRSColorPalette.allCases {
      model.add(SRSColorPaletteItem(palette: palette,
                                    isSelected: palette == current,
                                    isDefault: palette == defaultPalette) { [weak self] in
          if palette != current {
            Settings.srsColorPalette = palette
            NotificationCenter.default.post(name: .srsColorPaletteChanged, object: nil)
          }
          self?.navigationController?.popViewController(animated: true)
        })
    }

    self.model = model
    styleRows(model)
    model.reloadTable()
  }
}

private class SRSColorPaletteItem: TableModelItem {
  let palette: SRSColorPalette
  let isSelected: Bool
  let isDefault: Bool
  let tapHandler: () -> Void

  init(palette: SRSColorPalette, isSelected: Bool, isDefault: Bool,
       tapHandler: @escaping () -> Void) {
    self.palette = palette
    self.isSelected = isSelected
    self.isDefault = isDefault
    self.tapHandler = tapHandler
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: SRSColorPaletteCell.self)
  }
}

private class SRSColorPaletteCell: TableModelCell {
  private static let categories = Array(SRSStageCategory.apprentice ... .burned)

  @TypedModelItem var item: SRSColorPaletteItem

  private let titleLabel = UILabel()
  private let swatchViews: [UIView]

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    var swatches = [UIView]()
    for _ in Self.categories {
      let swatch = UIView()
      swatch.layer.cornerRadius = 5
      swatch.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        swatch.widthAnchor.constraint(equalToConstant: 24),
        swatch.heightAnchor.constraint(equalToConstant: 10),
      ])
      swatches.append(swatch)
    }
    swatchViews = swatches

    super.init(style: style, reuseIdentifier: reuseIdentifier)

    titleLabel.font = UIFontMetrics(forTextStyle: .body)
      .scaledFont(for: UIFont.systemFont(ofSize: 15, weight: .medium))
    titleLabel.textColor = TKMStyle.Color.label
    titleLabel.adjustsFontForContentSizeCategory = true

    let swatchRow = UIStackView(arrangedSubviews: swatchViews)
    swatchRow.axis = .horizontal
    swatchRow.spacing = 6

    let stack = UIStackView(arrangedSubviews: [titleLabel, swatchRow])
    stack.axis = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(stack)

    let margins = contentView.layoutMarginsGuide
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
      stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    let defaultText = item.isDefault ? " (default)" : ""
    titleLabel.text = "\(item.palette.description)\(defaultText)"
    accessoryType = item.isSelected ? .checkmark : .none
    accessibilityIdentifier = "srsColorPalette.\(item.palette.rawValue)"

    for (swatch, category) in zip(swatchViews, Self.categories) {
      swatch.backgroundColor = TKMStyle.color(forSRSStageCategory: category,
                                              palette: item.palette)
    }
  }

  override func didSelect() {
    item.tapHandler()
  }
}
