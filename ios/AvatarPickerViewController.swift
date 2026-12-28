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

import PhotosUI
import UIKit
import UniformTypeIdentifiers

class AvatarPickerViewController: UIViewController, TKMViewController, UICollectionViewDataSource,
  UICollectionViewDelegate, PHPickerViewControllerDelegate {
  private static let cellReuseID = "AvatarGridCell"
  private static let headerReuseID = "AvatarPickerHeaderView"

  private let avatarStore: UserAvatarStore
  private let avatars = BuiltInAvatar.allCases
  private let nd = NotificationDispatcher()
  private var collectionView: UICollectionView!

  var canSwipeToGoBack: Bool { true }

  init(avatarStore: UserAvatarStore = .shared) {
    self.avatarStore = avatarStore
    super.init(nibName: nil, bundle: nil)
    title = "Profile Picture"
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = TKMStyle.Color.background

    collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    collectionView.backgroundColor = TKMStyle.Color.background
    collectionView.alwaysBounceVertical = true
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(AvatarGridCell.self,
                            forCellWithReuseIdentifier: Self.cellReuseID)
    collectionView.register(AvatarPickerHeaderView.self,
                            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                            withReuseIdentifier: Self.headerReuseID)

    view.addSubview(collectionView)
    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: view.topAnchor),
      collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])

    nd.add(name: .userAvatarChanged) { [weak self] _ in
      self?.refreshUI()
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    refreshUI()
  }

  private func makeLayout() -> UICollectionViewCompositionalLayout {
    UICollectionViewCompositionalLayout { _, environment in
      let containerWidth = environment.container.effectiveContentSize.width
      let horizontalInset: CGFloat = containerWidth > TKMStyle.Metrics.readableWidthThreshold
        ? floor((containerWidth - TKMStyle.Metrics.maxReadableWidth) / 2)
        : 20
      let usableWidth = max(240, containerWidth - horizontalInset * 2)
      let spacing: CGFloat = 14
      let columns = max(4, min(6, Int(floor((usableWidth + spacing) / (76 + spacing)))))
      let itemDimension = floor((usableWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns))

      let itemSize =
        NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                               heightDimension: .absolute(itemDimension))
      let item = NSCollectionLayoutItem(layoutSize: itemSize)

      let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0),
                                             heightDimension: .absolute(itemDimension))
      let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize,
                                                     subitem: item,
                                                     count: columns)
      group.interItemSpacing = .fixed(spacing)

      let section = NSCollectionLayoutSection(group: group)
      section.interGroupSpacing = spacing
      section.contentInsets = NSDirectionalEdgeInsets(top: 12,
                                                      leading: horizontalInset,
                                                      bottom: 32,
                                                      trailing: horizontalInset)

      let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0),
                                              heightDimension: .estimated(240))
      let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize,
                                                               elementKind: UICollectionView
                                                                 .elementKindSectionHeader,
                                                               alignment: .top)
      section.boundarySupplementaryItems = [header]
      return section
    }
  }

  private func refreshUI() {
    guard isViewLoaded else { return }
    collectionView.reloadData()
  }

  // MARK: - Actions

  private func presentPhotoPicker() {
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    present(picker, animated: true)
  }

  private func resetToDefault() {
    avatarStore.resetToDefault()
  }

  private func showPhotoError(_ message: String) {
    let alert = UIAlertController(title: "Couldn't Load Photo",
                                  message: message,
                                  preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default))
    present(alert, animated: true)
  }

  // MARK: - PHPickerViewControllerDelegate

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    let avatarStore = self.avatarStore
    let expectedVersion = avatarStore.currentSelectionVersion
    picker.dismiss(animated: true) { [weak self] in
      guard let self = self, let itemProvider = results.first?.itemProvider else { return }

      let handleLoadedImage: (UIImage?, Error?) -> Void = { [weak self] image, error in
        if let error = error {
          NSLog("Failed to load picked avatar photo: \(error)")
        }
        guard let image = image else {
          DispatchQueue.main.async {
            guard avatarStore.currentSelectionVersion == expectedVersion else { return }
            self?.showPhotoError("Please choose a different image from your photo library.")
          }
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            try avatarStore.setCustomPhoto(image, expectedVersion: expectedVersion)
          } catch {
            NSLog("Failed to save custom avatar photo: \(error)")
            DispatchQueue.main.async {
              guard avatarStore.currentSelectionVersion == expectedVersion else { return }
              self?.showPhotoError("Unable to save the selected photo.")
            }
          }
        }
      }

      if itemProvider.canLoadObject(ofClass: UIImage.self) {
        itemProvider.loadObject(ofClass: UIImage.self) { object, error in
          handleLoadedImage(object as? UIImage, error)
        }
      } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
        itemProvider
          .loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
            handleLoadedImage(data.flatMap(UIImage.init(data:)), error)
          }
      } else {
        self.showPhotoError("The selected item isn't a supported image format.")
      }
    }
  }

  // MARK: - UICollectionViewDataSource

  func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
    avatars.count
  }

  func collectionView(_ collectionView: UICollectionView,
                      cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.cellReuseID,
                                                  for: indexPath) as! AvatarGridCell
    let avatar = avatars[indexPath.item]
    let isSelected = (avatarStore.selection == .builtIn(avatar))
    cell.configure(avatar: avatar, isSelected: isSelected)
    return cell
  }

  func collectionView(_ collectionView: UICollectionView,
                      viewForSupplementaryElementOfKind kind: String,
                      at indexPath: IndexPath) -> UICollectionReusableView {
    let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind,
                                                                 withReuseIdentifier: Self
                                                                   .headerReuseID,
                                                                 for: indexPath) as! AvatarPickerHeaderView
    let selection = avatarStore.selection
    header.configure(image: avatarStore.currentImage(),
                     selectionName: selection.displayName,
                     canReset: !selection.isDefault,
                     onChoosePhoto: { [weak self] in self?.presentPhotoPicker() },
                     onReset: { [weak self] in self?.resetToDefault() })
    return header
  }

  // MARK: - UICollectionViewDelegate

  func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    let avatar = avatars[indexPath.item]
    avatarStore.selectBuiltIn(avatar)
  }
}

// MARK: - Header View

private final class AvatarPickerHeaderView: UICollectionReusableView {
  private let previewCard = UIView()
  private let previewRing = CircularRingView()
  private let previewImageView = CircularImageView()
  private let nameLabel = UILabel()
  private let choosePhotoButton = UIButton(type: .system)
  private let resetButton = UIButton(type: .system)
  private let sectionTitleLabel = UILabel()

  private var onChoosePhoto: (() -> Void)?
  private var onReset: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)

    previewCard.backgroundColor = TKMStyle.Color.cellBackground
    previewCard.layer.cornerRadius = 16
    previewCard.layer.cornerCurve = .continuous
    previewCard.layer.borderWidth = 1
    previewCard.translatesAutoresizingMaskIntoConstraints = false

    previewRing.backgroundColor = TKMStyle.Color.cellBackground
    previewRing.ringWidth = 2
    previewRing.ringColor = TKMStyle.Color.cardBorder
    previewRing.translatesAutoresizingMaskIntoConstraints = false

    previewImageView.contentMode = .scaleAspectFill
    previewImageView.clipsToBounds = true
    previewImageView.backgroundColor = TKMStyle.Color.grey80
    previewImageView.translatesAutoresizingMaskIntoConstraints = false
    previewRing.addSubview(previewImageView)

    nameLabel.font = UIFontMetrics(forTextStyle: .headline)
      .scaledFont(for: UIFont.systemFont(ofSize: 17, weight: .bold))
    nameLabel.textColor = TKMStyle.Color.label
    nameLabel.adjustsFontForContentSizeCategory = true
    nameLabel.textAlignment = .center

    var photoTitle = AttributedString("Choose Photo")
    photoTitle.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
    var photoConfig = UIButton.Configuration.filled()
    photoConfig.baseBackgroundColor = TKMStyle.Color.accent
    photoConfig.baseForegroundColor = .white
    photoConfig.image = UIImage(systemName: "photo.on.rectangle",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13,
                                                                               weight: .semibold))
    photoConfig.imagePadding = 6
    photoConfig.attributedTitle = photoTitle
    photoConfig.titleLineBreakMode = .byTruncatingTail
    photoConfig.cornerStyle = .capsule
    photoConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10,
                                                        trailing: 14)
    choosePhotoButton.configuration = photoConfig
    choosePhotoButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    choosePhotoButton.accessibilityIdentifier = "avatar.choosePhoto"
    choosePhotoButton.addTarget(self, action: #selector(didTapChoosePhoto), for: .touchUpInside)

    var resetTitle = AttributedString("Reset")
    resetTitle.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
    var resetConfig = UIButton.Configuration.tinted()
    resetConfig.baseBackgroundColor = TKMStyle.Color.grey66
    resetConfig.baseForegroundColor = TKMStyle.Color.label
    resetConfig.image = UIImage(systemName: "arrow.counterclockwise",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13,
                                                                               weight: .semibold))
    resetConfig.imagePadding = 6
    resetConfig.attributedTitle = resetTitle
    resetConfig.titleLineBreakMode = .byTruncatingTail
    resetConfig.cornerStyle = .capsule
    resetConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10,
                                                        trailing: 14)
    resetButton.configuration = resetConfig
    resetButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    resetButton.accessibilityIdentifier = "avatar.reset"
    resetButton.addTarget(self, action: #selector(didTapReset), for: .touchUpInside)

    let buttonStack = UIStackView(arrangedSubviews: [choosePhotoButton, resetButton])
    buttonStack.axis = .horizontal
    buttonStack.alignment = .center
    buttonStack.spacing = 10

    let cardStack = UIStackView(arrangedSubviews: [previewRing, nameLabel, buttonStack])
    cardStack.axis = .vertical
    cardStack.alignment = .center
    cardStack.spacing = 12
    cardStack.setCustomSpacing(16, after: nameLabel)
    cardStack.translatesAutoresizingMaskIntoConstraints = false
    previewCard.addSubview(cardStack)

    sectionTitleLabel.text = "TSURUKAME ICONS"
    sectionTitleLabel.font = UIFontMetrics(forTextStyle: .footnote)
      .scaledFont(for: UIFont.systemFont(ofSize: 12, weight: .semibold))
    sectionTitleLabel.textColor = TKMStyle.Color.grey33
    sectionTitleLabel.adjustsFontForContentSizeCategory = true
    sectionTitleLabel.translatesAutoresizingMaskIntoConstraints = false

    addSubview(previewCard)
    addSubview(sectionTitleLabel)

    NSLayoutConstraint.activate([
      previewRing.widthAnchor.constraint(equalToConstant: 100),
      previewRing.heightAnchor.constraint(equalToConstant: 100),
      previewImageView.centerXAnchor.constraint(equalTo: previewRing.centerXAnchor),
      previewImageView.centerYAnchor.constraint(equalTo: previewRing.centerYAnchor),
      previewImageView.widthAnchor.constraint(equalToConstant: 92),
      previewImageView.heightAnchor.constraint(equalToConstant: 92),

      previewCard.topAnchor.constraint(equalTo: topAnchor, constant: 16),
      previewCard.leadingAnchor.constraint(equalTo: leadingAnchor),
      previewCard.trailingAnchor.constraint(equalTo: trailingAnchor),

      cardStack.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 20),
      cardStack.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -20),
      cardStack.leadingAnchor.constraint(greaterThanOrEqualTo: previewCard.leadingAnchor,
                                         constant: 16),
      cardStack.trailingAnchor.constraint(lessThanOrEqualTo: previewCard.trailingAnchor,
                                          constant: -16),
      cardStack.centerXAnchor.constraint(equalTo: previewCard.centerXAnchor),

      sectionTitleLabel.topAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: 22),
      sectionTitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      sectionTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
      sectionTitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
    ])

    updateBorderColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateBorderColors()
  }

  private func updateBorderColors() {
    previewCard.layer.borderColor = TKMStyle.Color.cardBorder
      .resolvedColor(with: traitCollection).cgColor
  }

  func configure(image: UIImage,
                 selectionName: String,
                 canReset: Bool,
                 onChoosePhoto: @escaping () -> Void,
                 onReset: @escaping () -> Void) {
    previewImageView.image = image
    nameLabel.text = selectionName
    resetButton.isEnabled = canReset
    self.onChoosePhoto = onChoosePhoto
    self.onReset = onReset
  }

  @objc private func didTapChoosePhoto() {
    onChoosePhoto?()
  }

  @objc private func didTapReset() {
    onReset?()
  }
}

// MARK: - Circular Helpers

private final class CircularRingView: UIView {
  private let ringLayer = CAShapeLayer()

  var ringColor: UIColor = TKMStyle.Color.cardBorder {
    didSet { updateRingColors() }
  }

  var ringWidth: CGFloat = 1.5 {
    didSet {
      ringLayer.lineWidth = ringWidth
      setNeedsLayout()
    }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    ringLayer.fillColor = UIColor.clear.cgColor
    ringLayer.lineWidth = ringWidth
    layer.addSublayer(ringLayer)
    updateRingColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let diameter = min(bounds.width, bounds.height)
    layer.cornerRadius = diameter / 2
    let inset = ringWidth / 2
    let rect = CGRect(x: (bounds.width - diameter) / 2,
                      y: (bounds.height - diameter) / 2,
                      width: diameter,
                      height: diameter).insetBy(dx: inset, dy: inset)
    ringLayer.frame = bounds
    ringLayer.path = UIBezierPath(ovalIn: rect).cgPath
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateRingColors()
  }

  private func updateRingColors() {
    ringLayer.strokeColor = ringColor.resolvedColor(with: traitCollection).cgColor
  }
}

private final class CircularImageView: UIImageView {
  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = min(bounds.width, bounds.height) / 2
  }
}

// MARK: - Grid Cell

private final class AvatarGridCell: UICollectionViewCell, UIPointerInteractionDelegate {
  private let ringView = CircularRingView()
  private let imageView = CircularImageView()
  private let checkmarkBadge = UIImageView()
  private var isAvatarSelected = false

  override init(frame: CGRect) {
    super.init(frame: frame)

    ringView.translatesAutoresizingMaskIntoConstraints = false
    ringView.backgroundColor = TKMStyle.Color.cellBackground
    ringView.ringWidth = 1.5
    contentView.addSubview(ringView)

    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.contentMode = .scaleAspectFill
    imageView.clipsToBounds = true
    imageView.backgroundColor = TKMStyle.Color.grey80
    ringView.addSubview(imageView)

    let checkConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)
    checkmarkBadge.image = UIImage(systemName: "checkmark.circle.fill",
                                   withConfiguration: checkConfig)
    checkmarkBadge.tintColor = TKMStyle.Color.accent
    checkmarkBadge.backgroundColor = TKMStyle.Color.cellBackground
    checkmarkBadge.layer.cornerRadius = 10
    checkmarkBadge.clipsToBounds = true
    checkmarkBadge.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(checkmarkBadge)

    NSLayoutConstraint.activate([
      ringView.topAnchor.constraint(equalTo: contentView.topAnchor),
      ringView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      ringView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      ringView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

      imageView.topAnchor.constraint(equalTo: ringView.topAnchor, constant: 4),
      imageView.leadingAnchor.constraint(equalTo: ringView.leadingAnchor, constant: 4),
      imageView.trailingAnchor.constraint(equalTo: ringView.trailingAnchor, constant: -4),
      imageView.bottomAnchor.constraint(equalTo: ringView.bottomAnchor, constant: -4),

      checkmarkBadge.widthAnchor.constraint(equalToConstant: 20),
      checkmarkBadge.heightAnchor.constraint(equalToConstant: 20),
      checkmarkBadge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),
      checkmarkBadge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1),
    ])

    addInteraction(UIPointerInteraction(delegate: self))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateRingAppearance()
  }

  override var isHighlighted: Bool {
    didSet {
      UIView.animate(withDuration: 0.12) {
        self.transform = self.isHighlighted
          ? CGAffineTransform(scaleX: 0.93, y: 0.93)
          : .identity
      }
    }
  }

  func configure(avatar: BuiltInAvatar, isSelected: Bool) {
    imageView.image = avatar.image
    isAvatarSelected = isSelected
    checkmarkBadge.isHidden = !isSelected
    updateRingAppearance()

    isAccessibilityElement = true
    accessibilityLabel = avatar.displayName
    accessibilityIdentifier = "avatar.\(avatar.rawValue)"
    accessibilityTraits = isSelected ? [.button, .selected] : .button
  }

  private func updateRingAppearance() {
    if isAvatarSelected {
      ringView.ringWidth = 3
      ringView.ringColor = TKMStyle.Color.accent
    } else {
      ringView.ringWidth = 1.5
      ringView.ringColor = TKMStyle.Color.cardBorder
    }
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    UIPointerStyle(effect: .lift(UITargetedPreview(view: ringView)))
  }
}
