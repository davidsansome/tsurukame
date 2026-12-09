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

protocol SearchResultViewControllerDelegate: NSObject {
  func searchResultSelected(subject: TKMSubject)
}

private func subjectMatchesQuery(subject: TKMSubject, query: String, kanaQuery: String) -> Bool {
  if subject.japanese.hasPrefix(query) {
    return true
  }
  for meaning in subject.meanings {
    if meaning.meaning.lowercased().hasPrefix(query) {
      return true
    }
  }
  for reading in subject.readings {
    if reading.reading.hasPrefix(kanaQuery) {
      return true
    }
  }
  return false
}

private func subjectMatchesQueryExactly(subject: TKMSubject, query: String,
                                        kanaQuery: String?) -> Bool {
  for meaning in subject.meanings {
    if meaning.meaning.lowercased() == query {
      return true
    }
  }
  if let kanaQuery = kanaQuery {
    for reading in subject.readings {
      if reading.reading == kanaQuery {
        return true
      }
    }
  }
  return false
}

private let kMaxResults = 50

// On iOS 26, assigning a UISearchBar directly to navigationItem.titleView causes UINavigationBar
// to host it in an augmented title view at 64pt height, stretching the bar while leaving the
// rightBarButtonItem platter positioned for a 54pt bar (5pt higher than the search field).
// Wrapping UISearchBar in a plain container view keeps the navigation bar at its standard height
// and vertically centers the search bar with the close/cancel button.
private final class SearchBarTitleView: UIView {
  init(searchBar: UISearchBar) {
    super.init(frame: .zero)
    searchBar.translatesAutoresizingMaskIntoConstraints = false
    addSubview(searchBar)
    NSLayoutConstraint.activate([
      searchBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      searchBar.trailingAnchor.constraint(equalTo: trailingAnchor),
      searchBar.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.layoutFittingExpandedSize.width, height: 44)
  }
}

class SearchResultViewController: UITableViewController, UISearchBarDelegate,
  SubjectDelegate {
  private var services: TKMServices!
  private weak var delegate: SearchResultViewControllerDelegate?

  private let searchBar = UISearchBar()
  private var allSubjects: [TKMSubject]?
  private var model: TableModel!
  private var queue: DispatchQueue?
  private lazy var cards = TableCards(tableView: tableView)

  func setup(services: TKMServices, delegate: SearchResultViewControllerDelegate) {
    self.services = services
    self.delegate = delegate
  }

  override func viewDidLoad() {
    queue = DispatchQueue(label: "tsurukame.search-results", qos: .userInitiated, attributes: [],
                          autoreleaseFrequency: .inherit,
                          target: DispatchQueue.global(qos: .userInitiated))

    // Configure the search bar and place it in the navigation bar's title area, with a Cancel
    // button next to it. We host a plain search bar here (rather than using a UISearchController)
    // so
    // it doesn't run a presentation animation that would slide it out of the navigation bar, and so
    // we get a working cancel button on iPad.
    searchBar.delegate = self
    searchBar.searchBarStyle = .minimal
    searchBar.autocapitalizationType = .none
    searchBar.accessibilityIdentifier = "search.searchBar"

    let originalSearchBarTintColor = searchBar.tintColor
    searchBar.tintColor = TKMStyle.Color.accent

    if #available(iOS 13, *) {
      let searchTextField = searchBar.searchTextField
      searchTextField.backgroundColor = TKMStyle.Color.cellBackground
      searchTextField.tintColor = originalSearchBarTintColor
    } else {
      for view in searchBar.subviews[0].subviews {
        if view.isKind(of: UITextField.self) {
          // Make the input field cursor dark blue.
          view.tintColor = originalSearchBarTintColor
        }
      }
    }

    navigationItem.titleView = SearchBarTitleView(searchBar: searchBar)
    let cancelButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                       action: #selector(cancelTapped))
    cancelButton.accessibilityIdentifier = "search.cancelButton"
    navigationItem.rightBarButtonItem = cancelButton

    // Add a little extra space at the top so the first result doesn't overlap the search bar that's
    // hosted in the navigation bar. The content still scrolls underneath the bar.
    tableView.contentInset.top = 64

    queue!.async {
      self.ensureAllSubjectsLoaded()
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    cards.layout()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    searchBar.becomeFirstResponder()
  }

  @objc private func cancelTapped() {
    dismiss(animated: true)
  }

  override func didReceiveMemoryWarning() {
    guard let queue = queue else {
      return
    }

    queue.sync {
      self.allSubjects = nil
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    guard let queue = queue else {
      return
    }
    super.viewWillDisappear(animated)
    queue.sync {
      self.allSubjects = nil
    }
  }

  private func ensureAllSubjectsLoaded() {
    if allSubjects == nil {
      allSubjects = services.localCachingClient.getAllSubjects()
    }
  }

  // MARK: - UISearchBarDelegate

  func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
    guard let queue = queue else {
      return
    }

    let query = searchText.lowercased()
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if query.isEmpty {
      return
    }
    queue.async {
      self.ensureAllSubjectsLoaded()

      var convertedAllCharacters = true
      let kanaQuery = TKMConvertKanaText(query, &convertedAllCharacters)
      let exactKanaQuery: String? = convertedAllCharacters ? kanaQuery : nil

      var results = [TKMSubject]()
      for subject in self.allSubjects! {
        if subjectMatchesQuery(subject: subject, query: query, kanaQuery: kanaQuery) {
          results.append(subject)
        }
      }

      // Sort the results before trimming the list to kMaxResults so exact matches are always
      // included.
      results.sort { a, b -> Bool in
        let aMatchesExactly = subjectMatchesQueryExactly(subject: a, query: query,
                                                         kanaQuery: exactKanaQuery)
        let bMatchesExactly = subjectMatchesQueryExactly(subject: b, query: query,
                                                         kanaQuery: exactKanaQuery)
        if aMatchesExactly, !bMatchesExactly {
          return true
        }
        if bMatchesExactly, !aMatchesExactly {
          return false
        }
        if a.level < b.level {
          return true
        }
        if a.level > b.level {
          return false
        }
        return false
      }

      if results.count > kMaxResults {
        results.removeLast(results.count - kMaxResults)
      }

      DispatchQueue.main.async {
        // If the query text changed since we started, don't update the list.
        let newQuery = searchBar.text!.lowercased()
        if query != newQuery {
          return
        }

        let model = MutableTableModel(tableView: self.tableView)
        model.addSection()
        for subject in results {
          let assignment = self.services.localCachingClient.getAssignment(subjectId: subject.id)
          model.add(SubjectListItem(subject: subject, assignment: assignment, delegate: self))
        }
        self.cards.prepare(model)
        self.model = model
        self.tableView.reloadData()
      }
    }
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    delegate?.searchResultSelected(subject: subject)
  }
}
