# Publish to the App Store

The iPhone, iPad, Apple Watch and Mac apps are released together from the same App Store Connect
record. Run these commands from the `ios` directory, in a checkout with no uncommitted changes.

## First time setup

1. Install fastlane

    ```
    brew install fastlane
    ```

1. Get an App Store API key

    1. Go to https://appstoreconnect.apple.com/access/integrations/api
    2. Create a new key, give it the "Admin" permission
    3. Download the key .p8 file
    4. Note the "Key ID" from the App Store Connect API page.
    5. Create a file `fastlane/app_store_api_key.json`:

        ```
        jq -n --arg key_id $KEY_ID --arg key "$(cat $KEY_P8_FILENAME)" \
          '{ issuer_id: "69a6de98-2c86-47e3-e053-5b8c7c11a4d1", key_id: $key_id, key: $key }' \
          > fastlane/app_store_api_key.json
        ```

1.  Log into the gcloud CLI so fastlane can manage certificates and provisioning
    profiles.

    ```
    gcloud auth application-default login
    ```

1.  Set up the Mac App Store version. The app record needs a macOS platform before
    `fastlane release` can upload the Mac build.

    1. Go to https://appstoreconnect.apple.com/apps/1367114761
    2. Click "Add Platform" and choose macOS. This can't be undone once a Mac build has been
       uploaded.

## Renew certificates after they expire

1.  Delete expired certificates: `fastlane match nuke distribution`
2.  Make new certificates: `fastlane match appstore`

`fastlane release` makes the Mac installer certificate if it's missing, but the commands above
don't replace it when it expires. Revoke it in the developer portal and delete it from the
certificates bucket first.

## Make release notes

1.  Find the tag of the last released version: `jj tag l`
2.  List the comments between then and now: `jj log -T builtin_log_oneline -r $LAST_TAG..@`
3.  Summarise them into the `fastlane/metadata/en-AU/release_notes.txt` file
4.  Commit them: `jj commit -m "Update release notes for $VERSION"`

## Update the screenshots

Do this when the app's appearance has changed. `fastlane release` doesn't take screenshots: it
replaces the ones in App Store Connect with whatever is committed.

1.  `scripts/snapshot-tests.sh --app-store`. This takes about 3 minutes, and renders:
    - iPhone 6.9" and iPad 13" screenshots into `fastlane/screenshots/en-AU`
    - Mac screenshots into `fastlane/screenshots_mac/en-AU`

    Add `--platform iphone`, `ipad` or `mac` to only render one of them.
2.  Look at them all, then commit them: `jj commit -m "Update App Store screenshots"`

They're rendered by the snapshot tests using fake data, so they don't need a WaniKani account. To
change which screens are shown, edit `SnapshotTests/AppStoreScreenshotTests.swift`. If App Store
Connect starts requiring different sizes, change the simulators in `scripts/snapshot-tests.sh` and
`expectedPixelSizes` in that file. It needs the iOS simulator runtime that's pinned in
`scripts/snapshot-tests.sh`.

App Store Connect rejects the iOS app without an Apple Watch screenshot. The script doesn't make
that one, so if the Watch app's appearance changes, replace
`fastlane/screenshots/en-AU/Watch-01_settings.png` by hand:

1.  Run the `Tsurukame Complication` scheme on a 46mm Apple Watch simulator, paired with an iPhone
    simulator that's logged in to Tsurukame so that the Watch app has data to show.
2.  `xcrun simctl io $WATCH_UDID screenshot fastlane/screenshots/en-AU/Watch-01_settings.png`

## Make a new release

1.  `fastlane release`. This builds the iOS and Mac apps, then uploads each one with its release
    notes and screenshots and submits it for review. If one fails, the other is still uploaded.
    Approved versions are released automatically, in phases.
2.  Go to https://appstoreconnect.apple.com/apps/1367114761/distribution/ios/version/inflight,
    and do the same for the macOS version:
    1.  Check "Sign-in required" and enter the test account credentials
    2.  Click "Add for review" and then "Ready for review"
3.  If `fastlane release` failed at the submission step, discard its signing changes with
    `git restore .`, then run `fastlane tag_release`. Otherwise it has already made the tag.
4.  `git push --tags`
5.  `fastlane new_version`