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
import SwiftUI
import UIKit

@available(iOS 15.0, *)
class ArtworkModelItem: TableModelItem {
  let subjectID: Int64

  init(subjectID: Int64) {
    self.subjectID = subjectID
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: ArtworkModelCell.self)
  }
}

@available(iOS 15.0, *)
@MainActor
class ArtworkModelCell: TableModelCell {
  @TypedModelItem var item: ArtworkModelItem

  private var hostingController: UIHostingController<AnyView>?
  private var lastSize: CGSize = .zero

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    let currentSize = contentView.bounds.size
    if currentSize != lastSize && currentSize.width > 0 {
      lastSize = currentSize
      updateHostingController(with: item.subjectID)
    }
  }

  private func updateHostingController(with subjectID: Int64) {
    var windowHeight: CGFloat

    if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
       let window = windowScene.windows.first {
      // If we have a window, we're guaranteed to have valid height and width
      windowHeight = window.bounds.height
    } else {
      // Fallback to main screen's dimensions if the window scene or the window itself is not
      // available
      windowHeight = UIScreen.main.bounds.height
    }

    let containerWidth = contentView.bounds.width
    let desiredHeight = windowHeight * 0.30
    let artworkView: some View = VStack(alignment: .center, spacing: 0) {
      if let artworkURLString = ArtworkManager.artworkFullURL(subjectID: subjectID),
         let url = URL(string: artworkURLString) {
        AsyncImage(url: url) { phase in
          switch phase {
          case .empty:
            ProgressView()
              .frame(width: containerWidth, height: desiredHeight)
          case let .success(image):
            image
              .resizable()
              .scaledToFit()
              .contentShape(Rectangle())
              .onTapGesture {
                self.presentFullWindowArtwork(url: url)
              }
          case .failure:
            Text("Error loading image")
          @unknown default:
            EmptyView()
          }
        }
        .frame(maxWidth: containerWidth, maxHeight: desiredHeight)
      } else {
        Text("Artwork not available for this subject ID.")
      }
    }
    .padding()
    .background(Color.white)
    .cornerRadius(10)
    .shadow(radius: 5)
    .frame(width: containerWidth, height: desiredHeight)

    if hostingController == nil {
      hostingController = UIHostingController(rootView: AnyView(artworkView))

      if let hostedView = hostingController?.view {
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hostedView)

        // Define constraints for hostedView
        NSLayoutConstraint.activate([
          hostedView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: -20),
          hostedView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: 20),
          hostedView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
        ])
      }
    } else {
      hostingController?.rootView = AnyView(artworkView)
    }
  }

  private func presentFullWindowArtwork(url: URL) {
    guard let topViewController = topPresentedViewController() else { return }

    let modalController = ArtworkViewerHostingController(url: url)
    modalController.underlyingViewController = owningViewController()
    modalController.previousFirstResponder = UIResponder.findCurrentFirstResponder()
    modalController.modalPresentationStyle = .overFullScreen
    modalController.modalTransitionStyle = .crossDissolve
    modalController.view.backgroundColor = .clear
    modalController.view.accessibilityViewIsModal = true

    topViewController.present(modalController, animated: true)
  }

  private func owningViewController() -> UIViewController? {
    var responder: UIResponder? = next
    while let current = responder {
      if let viewController = current as? UIViewController {
        return viewController
      }
      responder = current.next
    }
    return nil
  }

  private func topPresentedViewController() -> UIViewController? {
    let windowScene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

    let window = windowScene?.windows.first { $0.isKeyWindow } ?? windowScene?.windows.first
    var current = window?.rootViewController

    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }

  override func update() {
    updateHostingController(with: item.subjectID)
  }
}

@available(iOS 15.0, *)
private struct FullWindowArtworkView: View {
  let url: URL
  let onDismiss: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.92)
        .ignoresSafeArea()
        .onTapGesture {
          onDismiss()
        }

      AsyncImage(url: url) { phase in
        switch phase {
        case .empty:
          ProgressView()
            .tint(.white)
        case let .success(image):
          ZoomableArtworkScrollView(image: image, onSingleTapOutsideZoom: onDismiss)
            .ignoresSafeArea()
        case .failure:
          Text("Error loading image")
            .foregroundColor(.white)
        @unknown default:
          EmptyView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

@available(iOS 15.0, *)
private struct ZoomableArtworkScrollView: UIViewRepresentable {
  let image: Image
  let onSingleTapOutsideZoom: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onSingleTapOutsideZoom: onSingleTapOutsideZoom)
  }

  func makeUIView(context: Context) -> UIScrollView {
    let scrollView = UIScrollView()
    scrollView.delegate = context.coordinator
    scrollView.minimumZoomScale = 1.0
    scrollView.maximumZoomScale = 4.0
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.showsVerticalScrollIndicator = false
    scrollView.backgroundColor = .clear
    scrollView.bouncesZoom = true

    let hostingController = UIHostingController(rootView: AnyView(image
        .resizable()
        .scaledToFit()))
    hostingController.view.backgroundColor = .clear
    hostingController.view.translatesAutoresizingMaskIntoConstraints = false

    scrollView.addSubview(hostingController.view)
    context.coordinator.hostedView = hostingController.view
    context.coordinator.hostingController = hostingController

    NSLayoutConstraint.activate([
      hostingController.view.leadingAnchor
        .constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      hostingController.view.trailingAnchor
        .constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      hostingController.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      hostingController.view.bottomAnchor
        .constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      hostingController.view.widthAnchor
        .constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
      hostingController.view.heightAnchor
        .constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
    ])

    let singleTap = UITapGestureRecognizer(target: context.coordinator,
                                           action: #selector(Coordinator.handleSingleTap(_:)))
    singleTap.numberOfTapsRequired = 1
    singleTap.cancelsTouchesInView = false
    singleTap.delaysTouchesEnded = false
    singleTap.delegate = context.coordinator
    scrollView.addGestureRecognizer(singleTap)

    return scrollView
  }

  func updateUIView(_: UIScrollView, context: Context) {
    context.coordinator.onSingleTapOutsideZoom = onSingleTapOutsideZoom
    context.coordinator.hostingController?.rootView = AnyView(image
      .resizable()
      .scaledToFit())
  }

  @MainActor
  final class Coordinator: NSObject, UIScrollViewDelegate,
    UIGestureRecognizerDelegate { var onSingleTapOutsideZoom: () -> Void
    weak var hostedView: UIView?
    var hostingController: UIHostingController<AnyView>?

    init(onSingleTapOutsideZoom: @escaping () -> Void) {
      self.onSingleTapOutsideZoom = onSingleTapOutsideZoom
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
      hostedView
    }

    func gestureRecognizer(_: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
      true
    }

    @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
      guard let scrollView = gesture.view as? UIScrollView else { return }
      if scrollView.zoomScale <= 1.01 {
        onSingleTapOutsideZoom()
      } else {
        scrollView.setZoomScale(1.0, animated: true)
      }
    }
  }
}

@available(iOS 15.0, *)
private final class ArtworkViewerHostingController: UIHostingController<FullWindowArtworkView> {
  weak var underlyingViewController: UIViewController?
  weak var previousFirstResponder: UIResponder?

  init(url: URL) {
    super.init(rootView: FullWindowArtworkView(url: url, onDismiss: {}))
    rootView = FullWindowArtworkView(url: url) { [weak self] in
      self?.dismissViewer(then: nil)
    }
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var canBecomeFirstResponder: Bool {
    true
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    becomeFirstResponder()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if !isFirstResponder {
      becomeFirstResponder()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    resignFirstResponder()
  }

  override func accessibilityPerformEscape() -> Bool {
    dismissViewer(then: nil)
    return true
  }

  override var keyCommands: [UIKeyCommand]? {
    [
      UIKeyCommand(title: "Close",
                   action: #selector(handleDismissOnly),
                   input: UIKeyCommand.inputEscape,
                   modifierFlags: []),
      UIKeyCommand(title: "Previous",
                   action: #selector(handleDismissAndForward(_:)),
                   input: UIKeyCommand.inputLeftArrow,
                   modifierFlags: []),
      UIKeyCommand(title: "Next",
                   action: #selector(handleDismissAndForward(_:)),
                   input: UIKeyCommand.inputRightArrow,
                   modifierFlags: []),
      UIKeyCommand(title: "Continue",
                   action: #selector(handleDismissAndForward(_:)),
                   input: "\r",
                   modifierFlags: []),
      UIKeyCommand(input: "\u{3}",
                   modifierFlags: [],
                   action: #selector(handleDismissAndForward(_:))),
    ]
  }

  private func findAction(for command: UIKeyCommand) -> (target: Any, action: Selector)? {
    guard let startResponder = underlyingViewController else { return nil }
    let inputsToMatch: [String] =
      command.input == "\u{3}" ? ["\u{3}", "\r"] : (command.input.map { [$0] } ?? [])

    var current: UIResponder? = startResponder
    while let responder = current {
      if let commands = responder.keyCommands {
        for candidate in commands where candidate.modifierFlags == command.modifierFlags {
          guard let candidateInput = candidate.input,
                inputsToMatch.contains(candidateInput),
                let action = candidate.action else {
            continue
          }
          if let target = responder.target(forAction: action, withSender: command),
             (target as AnyObject).responds(to: action) {
            return (target, action)
          }
        }
      }
      current = responder.next
    }
    return nil
  }

  private func dismissViewer(then afterDismiss: (() -> Void)?) {
    guard !isBeingDismissed else { return }
    let responderToRestore = previousFirstResponder

    dismiss(animated: true) {
      if let responderToRestore,
         Self.isInWindowHierarchy(responderToRestore),
         responderToRestore.canBecomeFirstResponder {
        responderToRestore.becomeFirstResponder()
      }
      afterDismiss?()
    }
  }

  private static func isInWindowHierarchy(_ responder: UIResponder) -> Bool {
    if let view = responder as? UIView {
      return view.window != nil
    }
    if let viewController = responder as? UIViewController {
      return viewController.viewIfLoaded?.window != nil
    }
    return true
  }

  @objc private func handleDismissOnly() {
    dismissViewer(then: nil)
  }

  @objc private func handleDismissAndForward(_ sender: UIKeyCommand) {
    let match = findAction(for: sender)
    dismissViewer {
      guard let match else { return }
      UIApplication.shared.sendAction(match.action, to: match.target, from: sender, for: nil)
    }
  }
}

private extension UIResponder {
  private weak static var capturedFirstResponder: UIResponder?

  static func findCurrentFirstResponder() -> UIResponder? {
    capturedFirstResponder = nil
    UIApplication.shared.sendAction(#selector(captureAsFirstResponder),
                                    to: nil, from: nil, for: nil)
    let responder = capturedFirstResponder
    capturedFirstResponder = nil
    return responder
  }

  @objc private func captureAsFirstResponder() {
    UIResponder.capturedFirstResponder = self
  }
}
