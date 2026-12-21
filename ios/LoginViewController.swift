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
import PromiseKit
import WaniKaniAPI

extension Notification.Name {
  static let logout = Notification.Name("kLogoutNotification")
}

private let kPrivacyPolicyURL = "https://github.com/davidsansome/tsurukame/wiki/Privacy-Policy"

protocol LoginViewControllerDelegate: AnyObject {
  func loginComplete()
}

// Colours for the form on the night background.
private let kFieldColor = UIColor(red: 0.059, green: 0.094, blue: 0.165, alpha: 1)
private let kFieldBorderColor = UIColor(red: 0.227, green: 0.290, blue: 0.420, alpha: 1)
private let kSecondaryOnNight = UIColor(red: 0.620, green: 0.651, blue: 0.722, alpha: 1)

class LoginViewController: UIViewController, UITextFieldDelegate {
  weak var delegate: LoginViewControllerDelegate?
  var forcedEmail: String?

  @IBOutlet private var signInLabel: UILabel!
  @IBOutlet private var emailField: UITextField!
  @IBOutlet private var passwordField: UITextField!
  @IBOutlet private var signInButton: UIButton!
  @IBOutlet private var apiTokenStack: UIStackView!
  @IBOutlet private var apiTokenField: UITextField!
  @IBOutlet private var pasteButton: UIButton!
  @IBOutlet private var secondaryButtonsStack: UIStackView!
  @IBOutlet private var createApiTokenButton: UIButton!
  @IBOutlet private var swapLoginMethodsButton: UIButton!
  @IBOutlet private var privacyPolicyLabel: UILabel!
  @IBOutlet private var privacyPolicyButton: UIButton!
  @IBOutlet private var activityIndicatorOverlay: UIView!
  @IBOutlet private var activityIndicator: UIActivityIndicatorView!

  override func viewDidLoad() {
    super.viewDidLoad()

    // The sign-in screen is always the night sea, whatever the system appearance.
    overrideUserInterfaceStyle = .dark

    if let forcedEmail = forcedEmail {
      emailField.text = forcedEmail
      emailField.isEnabled = false
    }

    if !FeatureFlags.showUsernamePasswordLogin {
      swapLoginMethodsButton.isHidden = true
      privacyPolicyLabel.isHidden = true
    }

    styleForNight()

    emailField.delegate = self
    passwordField.delegate = self
    apiTokenField.delegate = self

    emailField.addTarget(self, action: #selector(textFieldDidChange), for: .editingChanged)
    passwordField.addTarget(self, action: #selector(textFieldDidChange), for: .editingChanged)
    apiTokenField.addTarget(self, action: #selector(textFieldDidChange), for: .editingChanged)
    textFieldDidChange(emailField)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = true

    #if targetEnvironment(macCatalyst)
      // Keep the macOS titlebar dark and hide the window title so dark-on-dark titlebar text
      // never appears over the night background.
      view.window?.overrideUserInterfaceStyle = .dark
      view.window?.windowScene?.titlebar?.titleVisibility = .hidden
    #endif
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    #if targetEnvironment(macCatalyst)
      view.window?.setInterfaceStyle(Settings.interfaceStyle)
    #endif
  }

  // MARK: - UITextFieldDelegate

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    if textField == emailField {
      passwordField.becomeFirstResponder()
    } else if textField == passwordField || textField == apiTokenField {
      didTapSignInButton()
    }
    return true
  }

  @objc func textFieldDidChange(_: UITextField) {
    updateSignInButtonState()
  }

  private func updateSignInButtonState() {
    var enabled = false
    if emailField.isHidden {
      enabled = !(apiTokenField.text?.isEmpty ?? true)
    } else {
      enabled = !(emailField.text?.isEmpty ?? true) && !(passwordField.text?.isEmpty ?? true)
    }
    signInButton.isEnabled = enabled
    signInButton.backgroundColor = enabled ? TKMStyle.Color.accent : kFieldBorderColor
  }

  // MARK: - Appearance

  private func styleForNight() {
    view.backgroundColor = TKMStyle.Color.night

    // The seal and the app's name above the form.
    let hanko = HankoView()
    hanko.transform = CGAffineTransform(rotationAngle: -3 * .pi / 180)
    hanko.layer.shadowColor = UIColor.black.cgColor
    hanko.layer.shadowOpacity = 0.35
    hanko.layer.shadowRadius = 14
    hanko.layer.shadowOffset = CGSize(width: 0, height: 10)
    let title = UILabel()
    title.text = "Tsurukame"
    title.font = UIFont.systemFont(ofSize: 34, weight: .heavy)
    title.textColor = TKMStyle.Color.onNight
    title.textAlignment = .center
    title.adjustsFontSizeToFitWidth = true
    title.minimumScaleFactor = 0.7
    title.accessibilityTraits = .header

    // The sea along the bottom.
    let waves = WavesView()
    waves.fillColor = UIColor(red: 0.133, green: 0.192, blue: 0.310, alpha: 1)
    waves.waveColor = UIColor(red: 0.200, green: 0.278, blue: 0.424, alpha: 1)
    waves.radius = 32

    // A dim gear in the corner for changing the API server. Rarely needed, so kept out of the way.
    let serverButton = UIButton(type: .system)
    serverButton.setImage(UIImage(systemName: "gearshape"), for: .normal)
    serverButton.tintColor = kSecondaryOnNight.withAlphaComponent(0.6)
    serverButton.accessibilityLabel = "API server"
    serverButton.addTarget(self, action: #selector(didTapServerButton), for: .touchUpInside)

    for v in [waves, hanko, title, serverButton] {
      v.translatesAutoresizingMaskIntoConstraints = false
    }
    view.insertSubview(waves, at: 0)
    view.addSubview(hanko)
    view.addSubview(title)
    view.insertSubview(serverButton, belowSubview: activityIndicatorOverlay)

    // Never vertically compress the labels when space is tight (e.g. shorter displays or
    // switching to email/password mode); shrink the seal (width priority 700) instead.
    for label in [title, signInLabel!, privacyPolicyLabel!] {
      label.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    // Center the whole content block (seal through secondary buttons) vertically between the top
    // safe area and the top-most visible footer element using equal-height spacer guides.
    let topSpacer = UILayoutGuide()
    let bottomSpacer = UILayoutGuide()
    view.addLayoutGuide(topSpacer)
    view.addLayoutGuide(bottomSpacer)

    let equalSpacers = topSpacer.heightAnchor.constraint(equalTo: bottomSpacer.heightAnchor)
    equalSpacers.priority = UILayoutPriority(500)
    let minBottomSpacer = bottomSpacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 12)
    minBottomSpacer.priority = UILayoutPriority(990)

    let hankoPreferredWidth = hanko.widthAnchor.constraint(equalToConstant: 96)
    hankoPreferredWidth.priority = UILayoutPriority(700)

    let footerTopAnchor = privacyPolicyLabel.isHidden
      ? privacyPolicyButton.topAnchor
      : privacyPolicyLabel.topAnchor

    NSLayoutConstraint.activate([
      serverButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      serverButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                                             constant: -8),
      serverButton.widthAnchor.constraint(equalToConstant: 44),
      serverButton.heightAnchor.constraint(equalToConstant: 44),

      waves.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      waves.heightAnchor.constraint(equalToConstant: 150),

      topSpacer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      topSpacer.bottomAnchor.constraint(equalTo: hanko.topAnchor),
      topSpacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 12),

      bottomSpacer.topAnchor.constraint(equalTo: secondaryButtonsStack.bottomAnchor),
      bottomSpacer.bottomAnchor.constraint(equalTo: footerTopAnchor),
      minBottomSpacer,
      equalSpacers,

      title.centerXAnchor.constraint(equalTo: signInLabel.centerXAnchor),
      title.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                                     constant: 16),
      title.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                                      constant: -16),
      title.bottomAnchor.constraint(equalTo: signInLabel.topAnchor, constant: -10),
      signInLabel.leadingAnchor
        .constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      signInLabel.trailingAnchor
        .constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      hanko.centerXAnchor.constraint(equalTo: signInLabel.centerXAnchor),
      hanko.bottomAnchor.constraint(equalTo: title.topAnchor, constant: -24),
      hankoPreferredWidth,
      hanko.heightAnchor.constraint(equalTo: hanko.widthAnchor,
                                    multiplier: HankoView.aspectRatio),
    ])

    // The storyboard's text shadows were for legibility over the old photo background.
    for label in [signInLabel!, privacyPolicyLabel!] {
      label.shadowColor = nil
    }
    for button in [signInButton!, pasteButton!, createApiTokenButton!, swapLoginMethodsButton!,
                   privacyPolicyButton!] {
      button.titleLabel?.shadowColor = nil
      button.setTitleShadowColor(nil, for: .normal)
      button.setTitleShadowColor(nil, for: .disabled)
    }

    signInLabel.textColor = TKMStyle.Color.onNightSecondary
    signInLabel.font = UIFont.systemFont(ofSize: 16, weight: .medium)
    privacyPolicyLabel.textColor = kSecondaryOnNight

    for field in [emailField!, passwordField!, apiTokenField!] {
      field.borderStyle = .none
      field.backgroundColor = kFieldColor
      field.textColor = TKMStyle.Color.onNight
      field.layer.cornerRadius = 14
      field.layer.cornerCurve = .continuous
      field.layer.borderWidth = 1
      field.layer.borderColor = kFieldBorderColor.cgColor
      field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
      field.leftViewMode = .always
      field.attributedPlaceholder = NSAttributedString(string: field.placeholder ?? "",
                                                       attributes: [
                                                         .foregroundColor: kSecondaryOnNight,
                                                       ])
    }

    signInButton.layer.cornerRadius = 14
    signInButton.layer.cornerCurve = .continuous
    signInButton.setTitleColor(.white, for: .normal)
    signInButton.setTitleColor(kSecondaryOnNight, for: .disabled)
    signInButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .bold)

    // Make the text fields as tall as the Sign in button. Below required so they give way when
    // collapsed by switching login method.
    for field in [emailField!, passwordField!, apiTokenField!] {
      let height = field.heightAnchor
        .constraint(equalToConstant: signInButton.intrinsicContentSize.height)
      height.priority = .required - 1
      height.isActive = true
    }

    for button in [pasteButton!, createApiTokenButton!, swapLoginMethodsButton!,
                   privacyPolicyButton!] {
      button.tintColor = TKMStyle.Color.onNight
      button.setTitleColor(TKMStyle.Color.onNight, for: .normal)
    }
  }

  // MARK: - Sign In flow

  @IBAction func didTapSignInButton() {
    if !signInButton.isEnabled {
      return
    }
    showActivityIndicatorOverlay(true)

    if !emailField.isHidden {
      let client = WaniKaniWebClient()
      let promise = client.login(email: emailField.text!, password: passwordField.text!)
      promise.done { result in
        NSLog("Login success!")
        Settings.userApiToken = result.apiToken
        Settings.userEmailAddress = self.emailField.text!

        self.delegate?.loginComplete()
      }.catch { error in
        if let wkError = error as? WaniKaniAPI.WaniKaniWebClientError,
           wkError == .accountHibernating {
          self.showHibernatingError()
        } else {
          self.showLoginError(error.localizedDescription)
        }
      }
    } else {
      let token = apiTokenField.text!
      let apiClient = WaniKaniAPIClient(apiToken: token, baseUrl: Settings.apiBaseUrl)
      let promise = apiClient.user(progress: Progress())
      promise.done { user in
        NSLog("Login success! User is at level: \(user.currentLevel)")
        Settings.userApiToken = token
        Settings.userEmailAddress = ""
        self.delegate?.loginComplete()
      }.catch { err in
        if let wkError = err as? WaniKaniAPIError,
           wkError.message?.contains("hibernating") ?? false {
          self.showHibernatingError()
        } else {
          self.showLoginError("Unable to login with API token! (\(err.localizedDescription))")
        }
      }
    }
  }

  @IBAction func didTapSwapLoginMethods() {
    swapLoginMethods(animated: true)
  }

  func swapLoginMethods(animated: Bool) {
    let apply = {
      let animatingInUserPass = self.emailField.isHidden
      self.emailField.isHidden = !animatingInUserPass
      self.passwordField.isHidden = !animatingInUserPass

      self.apiTokenStack.isHidden = animatingInUserPass
      self.createApiTokenButton.isHidden = animatingInUserPass

      self.emailField.alpha = animatingInUserPass ? 1 : 0
      self.passwordField.alpha = animatingInUserPass ? 1 : 0
      self.apiTokenStack.alpha = animatingInUserPass ? 0 : 1
    }
    let finish = {
      let title = self.emailField.isHidden ? "Use email and password" : "Use API token"
      self.swapLoginMethodsButton.setTitle(title, for: .normal)
      self.updateSignInButtonState()
    }
    if animated {
      UIView.animate(withDuration: 0.1,
                     delay: 0.0,
                     options: [.curveLinear],
                     animations: apply) { _ in
        finish()
      }
    } else {
      apply()
      finish()
    }
  }

  @IBAction func didTapPasteButton(_: Any) {
    if let text = UIPasteboard.general.string {
      apiTokenField.text = text
      updateSignInButtonState()
    }
  }

  @IBAction func didTapCreateApiTokenButton(_: Any) {
    UIApplication.shared
      .open(URL(string: "https://www.wanikani.com/settings/personal_access_tokens")!)
  }

  // MARK: - Errors and competion

  func showLoginError(_ message: String) {
    DispatchQueue.main.async {
      let c = UIAlertController(title: "Error", message: message, preferredStyle: .alert)
      c.addAction(UIAlertAction(title: "Close", style: .cancel, handler: nil))
      self.present(c, animated: true, completion: nil)
      self.showActivityIndicatorOverlay(false)
    }
  }

  func showHibernatingError() {
    present(CommonErrors.getHibernatingAccountAlertController(), animated: true,
            completion: nil)
    showActivityIndicatorOverlay(false)
  }

  func showActivityIndicatorOverlay(_ visible: Bool) {
    view.endEditing(true)
    activityIndicatorOverlay.isHidden = !visible
    activityIndicator.isHidden = !visible
    if visible {
      activityIndicator.startAnimating()
    } else {
      activityIndicator.stopAnimating()
    }
  }

  // MARK: - API server

  @objc private func didTapServerButton() {
    ApiBaseUrlAlert.present(from: self) { _ in }
  }

  // MARK: - Privacy policy

  @IBAction func didTapPrivacyPolicyButton() {
    let url = URL(string: kPrivacyPolicyURL)!
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }
}
