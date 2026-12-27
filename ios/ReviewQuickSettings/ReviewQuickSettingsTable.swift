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

class ReviewQuickSettingsTable: UIViewController, UITableViewDelegate {
  weak var delegate: ReviewQuickSettingsMenuDelegate?
  var services: TKMServices
  var model: TableModel!

  var tableView: UITableView!

  init(services: TKMServices, delegate: ReviewQuickSettingsMenuDelegate?) {
    self.services = services
    self.delegate = delegate
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    tableView = UITableView(frame: .zero, style: .grouped)
    tableView.delegate = self
    // The menu slides in like a night sky beside the review.
    tableView.backgroundColor = TKMStyle.Color.night
    tableView.separatorColor = UIColor.white.withAlphaComponent(0.12)
    view = tableView
  }

  func rerender() {}

  override var preferredStatusBarStyle: UIStatusBarStyle {
    .lightContent
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    rerender()
  }

  // MARK: - UITableViewDelegate

  func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView,
                 forSection section: Int) {
    if let header = view as? UITableViewHeaderFooterView,
       let title = tableView.dataSource?.tableView?(tableView, titleForHeaderInSection: section) {
      var config = header.defaultContentConfiguration()
      config.attributedText = NSAttributedString(string: title.uppercased(), attributes: [
        .font: UIFont.systemFont(ofSize: 12, weight: .bold),
        .foregroundColor: TKMStyle.Color.onNightSecondary,
        .kern: 1.6,
      ])
      header.contentConfiguration = config
    }
  }

  func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView,
                 forSection section: Int) {
    if let footer = view as? UITableViewHeaderFooterView,
       let title = tableView.dataSource?.tableView?(tableView, titleForFooterInSection: section) {
      var config = footer.defaultContentConfiguration()
      config.text = title
      config.textProperties.color = TKMStyle.Color.onNightSecondary
      footer.contentConfiguration = config
    }
  }

  func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell,
                 forRowAt _: IndexPath) {
    cell.backgroundColor = tableView.backgroundColor
    if let basicCell = cell as? BasicModelCell, let customColor = basicCell.item.textColor {
      cell.textLabel?.textColor = customColor
    } else {
      cell.textLabel?.textColor = TKMStyle.Color.onNight
    }
    cell.detailTextLabel?.textColor = TKMStyle.Color.onNightSecondary
    cell.imageView?.tintColor = TKMStyle.Color.onNight
    cell.tintColor = TKMStyle.Color.onNight
    cell.separatorInset = .zero

    // Disclosure indicators don't take the cell's tint color, so we have to change the button's
    // image manually.
    if cell.accessoryType == .disclosureIndicator {
      // Find the button in the cell.
      if let button = cell.subviews.first(where: {
        $0.isKind(of: UIButton.self)
      }) as? UIButton {
        if let image = button.backgroundImage(for: .normal) {
          button.setBackgroundImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
          button.tintColor = TKMStyle.Color.onNight
        }
      }
    }
  }
}

class ReviewQuickSettingsChoiceMenu<T: SettingProtocol>: ReviewQuickSettingsTable
  where T.ValueType: Equatable {
  private let choiceList: SettingChoiceList<T>

  init(choiceList: SettingChoiceList<T>,
       services: TKMServices,
       delegate: ReviewQuickSettingsMenuDelegate?) {
    self.choiceList = choiceList
    super.init(services: services, delegate: delegate)
  }

  override func rerender() {
    let model = MutableTableModel(tableView: tableView, delegate: self)
    choiceList.populate(model, sectionTitle: choiceList.title) { [weak self] value in
      guard let self else { return }
      self.choiceList.saveFn?(value, self)
      self.delegate?.quickSettingsChanged()
      self.rerender()
    }
    self.model = model
    model.reloadTable()
  }
}

class ReviewQuickSettingsFontsMenu: ReviewQuickSettingsTable {
  private var fontsController: FontsListController?

  override func viewDidLoad() {
    super.viewDidLoad()
    fontsController = FontsListController(services: services,
                                          tableView: tableView,
                                          presentingViewController: self,
                                          appearance: .quickSettings,
                                          onSelectionChanged: { [weak self] in
                                            self?.delegate?.quickSettingsChanged()
                                          },
                                          onRerender: { [weak self] in
                                            self?.rerender()
                                          })
  }

  override func rerender() {
    guard let fontsController else { return }
    let model = MutableTableModel(tableView: tableView, delegate: self)
    fontsController.populate(model)
    self.model = model
    model.reloadTable()
  }
}
