unit LetsAssistStrings;

{$mode objfpc}{$H+}

interface

{ Everything the application says to the person using it.

  One place, and it is a resourcestring section rather than a table of our
  own, because Free Pascal already has this: the compiler collects every
  resourcestring in the project into a .po file, which is the format
  translators work in, and TranslateUnitResourceStrings replaces them at run
  time without a line of the program knowing. Inventing a container here would
  have thrown that away.

  Two rules for what goes in.

  Whole sentences, never fragments joined at run time. A sentence assembled
  from pieces can be translated into English and into nothing else: word order
  is not a property every language shares, and 'Connecting to ' + Host has
  already decided where the address goes. Where a value belongs inside a
  sentence it is a %s or a %d and the sentence stays whole.

  And no string outside this unit. That is the part worth keeping honest:
  scattered strings were how the interface came to be half in one language and
  half in another, and how one of them survived a search that translated the
  rest - it was sitting in a unit that talks to NetBird, where nobody thought
  to look for prose.

  English is the only language here today. Other languages arrive as .po files
  beside the executable and need no change to this unit. }

resourcestring
  StrPermissionsTitle = 'Permissions';
  StrPermissionsRequired = 'Permissions required';
  StrPermissionsMessage = 'LetsAssist needs %s, %s and %s to receive remote assistance on this Mac.';
  StrPermissionsIntro = 'Enable these permissions to receive remote assistance on this Mac.';
  StrPermissionsHelp = 'Enable LetsAssist in each System Settings page. If it is not listed under Full Disk Access, add this app with the + button. Quit and reopen LetsAssist if macOS asks.';
  StrConfigurePermissions = 'Configure permissions';
  StrOpenSystemSettings = 'Open System Settings';
  StrPermissionEnabled = 'Enabled';
  StrPermissionDisabled = 'Not enabled';
  StrPermissionUnknown = 'Unable to verify';
  StrPermissionOpenFailed = 'Could not open System Settings. Open Privacy & Security manually.';
  StrAccessibilityPermission = 'Accessibility';
  StrDeviceControlPermission = 'Device Control and Data Access';
  StrAccessibilityDescription = 'Allow LetsAssist to control the mouse and keyboard.';
  StrScreenRecordingPermission = 'Screen & System Audio Recording';
  StrLegacyScreenRecordingPermission = 'Screen Recording';
  StrScreenRecordingDescription = 'Allow LetsAssist to share the contents of your screen.';
  StrFullDiskPermission = 'Full Disk Access';
  StrFullDiskDescription = 'Allow file transfers to access protected folders.';
  StrDiagnosticPreferencesFailed = 'Unable to save diagnostic preferences: ';
  StrSessionActive = 'LetsAssist session active';
  StrRemoteControlActive = 'Remote support in progress. Click here to suspend it immediately';
  StrRemoteControlSuspended = 'Remote support suspended. Click here to reactivate it';
  StrWallpaperFailed = 'The remote computer could not change the desktop wallpaper.';
  StrScreenResolutionFailed = 'The remote computer could not change the screen resolution.';
  StrRetinaDisplayMode = 'Retina';
  StrDefaultDisplayMode = 'default';
  StrVideoQualityFailed = 'The remote computer could not change the video quality.';
  StrQualityMonitorNames = 'FPS'#10'Bitrate'#10'Encoder'#10'Decoder'#10'NetBird'#10'Rendezvous'#10'Proxy Assisted'#10'Proxy Technician';
  StrQualityMonitorSaveFailed = 'Unable to save the session monitor setting: %s';
  StrPreparingProxyConnection = 'Preparing connection through proxy...';
  StrProxyApplied = 'Proxy settings applied.';
  StrProxyApplyFailed = 'Proxy settings saved, but could not be applied: %s';
  StrApplyProxyFirst = 'Apply valid proxy settings first.';
  StrApplyProxyBeforeConnect = 'Apply valid proxy settings before connecting.';


  StrLegacyRemoteId = 'Enter the new 12-digit ID shown on the remote computer.';

  { The window and its two pages. }
  StrSettingsButton = 'Settings';
  StrMainPageButton = 'Main page';
  StrBackButton = 'Back';
  StrSettingsHint = 'Connection settings, screen sharing, and diagnostics';
  StrRendezvousReady = 'Rendezvous: reachable';
  StrRendezvousUnavailable = 'Rendezvous: not reachable';
  StrLanPeerReady = 'LAN: another LetsAssist peer is available';
  StrLanPeerUnavailable = 'LAN: no other LetsAssist peer available';
  StrStarting = 'Starting...';
  StrReceiveTitle = 'Get help';
  StrCopyIdAndPassword = 'Copy ID and password';
  StrCannotOpenNetBirdDashboard = 'Could not open the NetBird Dashboard. Open %s in your browser.';
  StrUpdateAvailable = 'LetsAssist %s is available. Click here to open the latest release on GitHub.';
  StrCannotOpenUpdatePage = 'Could not open the latest release. Open %s in your browser.';
  StrOpenNetBirdForToken = 'Open NetBird to create an Access Token';
  StrOpenNetBirdSetupKeys = 'Open NetBird to create a Setup Key';
  StrNetBirdTokenPath = 'In NetBird Cloud, select or create a service user, then open Access Tokens.';
  StrLocalIdLabel = 'ID';
  StrLocalPasswordLabel = 'One-time password';
  StrConnectToTitle = 'Provide support';
  StrRemoteIdHint = 'Remote ID or address';
  StrConnectButton = 'Connect';

  { Dialling, and the reasons it does not go anywhere. }
  StrEnterRemoteId = 'Enter the remote computer''s ID or address.';
  StrSessionAlreadyRunning = 'Disconnect from the current session before connecting to another computer.';
  StrOwnNumberDialled = 'This is your own ID. Enter the ID of the computer you want to connect to.';
  StrLanLookupInProgress = 'Local network lookup is still in progress.';
  StrLookingForLanComputer = 'Looking for computer %s on the local network...';
  StrLookingForComputer = 'Finding computer %s...';
  StrRendezvousUnreachable = 'Unable to reach the connection service. Please try again.';
  StrNoAnswerFromComputer = 'Computer %s is not responding. Make sure it is on and LetsAssist is running.';

  { Proving the password, on both sides. }
  StrTechnicianAskingPassword = 'A support technician is trying to connect.';
  StrCheckingPassword = 'Verifying password...';
  StrPasswordVerified = 'Password verified. Establishing the connection...';
  StrPasswordEntryExpired = 'The connection ended before password entry was completed. Please connect again.';
  StrPasswordRefused = 'Password not accepted.';
  StrPasswordRefusedWithReason = 'Password not accepted: %s';
  StrConnectionAttemptRefused = 'Connection request denied.';
  StrTooManyAttempts = 'Too many attempts. Try again in %d seconds.';
  StrConnectionCancelled = 'Connection canceled.';
  StrCheckFailed = 'Verification failed: %s';
  StrPasswordFormatWrong = 'Enter a valid temporary password.';

  { The private network. }
  StrPreparingPrivateNetwork = 'Setting up the private connection...';
  StrNetworkCredentialReceived = 'Private network credentials received from the support technician.';
  StrWaitingForTechnician = 'Waiting for the technician to connect...';
  StrNoSessionKeyCreated = 'Unable to create a session key: %s';
  StrConnectingOverPrivateNetwork = 'Connecting through the private network...';
  StrNoSessionRemoteSilent = 'Unable to connect. The remote computer is not responding.';
  StrNoTechnicianConnected = 'No support technician is connected.';

  { Connecting, and what stops it. }
  StrConnectingTo = 'Connecting to %s...';
  StrConnectionFailed = 'Connection failed: %s';
  StrAddressUnusable = 'Invalid address: %s';

  { The settings panel. }
  StrMenuGeneral = 'General';
  StrMenuNetwork = 'Network';
  StrMenuDiagnostics = 'Diagnostics';
  StrSaveButton = 'Save';
  StrCheckButton = 'Verify';
  StrOpenDiagnosticsButton = 'Open log window';
  StrNetworkPageIntro = 'LetsAssist uses your NetBird account to connect both computers over a private network. Your credentials are protected on this computer and are never sent to the connection service.';
  StrSignInMethod = 'Authentication method';
  StrTokenDescription = 'Creates a single-use setup key for each session. Requires a personal access token with the Admin role. Keep this token private: it grants administrative access to your NetBird account.';
  StrSetupKeyDescription = 'Create a reusable, ephemeral setup key in the NetBird dashboard. Use a short expiration period and assign a group with limited access to restrict what connected devices can reach.';
  StrManagementServer = 'Management server (leave blank to use NetBird Cloud)';
  StrGeneralPageIntro = 'Choose what to share and how this computer handles connections.';
  StrListeningPort = 'Listening port (UDP)';
  StrSavePort = 'Save port';
  StrPortRestartHint = 'Changes take effect the next time you start LetsAssist.';
  StrPortSaved = 'Port saved. Restart LetsAssist to use it.';
  StrPortInvalid = 'Enter a port from 1 to 65535.';
  StrPortReadError = 'Could not read the saved port: %s';
  StrPortSaveError = 'Could not save the port: %s';
  StrMonitorCaption = 'Screen to share';
  StrVideoProfileCaption = 'Video quality';
  StrTestModeCaption = 'Automatically accept connections and request remote control. For development use only.';
  StrDiagnosticsPageIntro = 'View session logs and troubleshooting tools.';
  StrSavedNoCredential = 'Settings saved. No credentials are configured for the selected method. Connections are limited to the local network.';
  StrSavedWillUseToken = 'Settings saved. A single-use setup key will be created for each session.';
  StrSavedWillUseSetupKey = 'Settings saved. Connections will use your setup key.';
  StrNotSaved = 'Unable to save settings: %s';
  StrCredentialsUnreadable = 'Unable to read the saved credentials on this computer. Reenter them and save your settings.';
  StrCheckNotAvailable = 'Credential verification is not available yet.';

  { Checking the personal access token. Four sentences that are joined with
    spaces, because which of them apply is decided by what NetBird answers -
    and each is whole on its own. }
  StrCheckAlreadyRunning = 'Verification is already in progress.';
  StrEnterTokenFirst = 'Enter a personal access token before verifying it.';
  StrCheckDidNotStart = 'Unable to start verification: %s';
  StrCheckInProgress = 'Verifying...';
  StrCheckReportFailed = 'Verification failed: %s';
  StrTokenValidForAccount = 'Token verified for account %s.';
  StrTokenValid = 'Token verified.';
  StrTokenCanMint = 'This token can create setup keys for your sessions.';
  StrTokenCannotMint = 'This token cannot access account information and may be unable to create setup keys. Use a token with the Admin role.';
  StrOpenAccessWarning = 'The "%s" rule allows unrestricted connections between all devices.';

  { Asking for the temporary password. }
  StrPasswordPromptCaption = 'Temporary password';
  StrPasswordPromptConnect = 'Connect';
  StrPasswordPromptCancel = 'Cancel';
  StrPasswordPromptForRemote = 'Enter the One-time password shown on the remote machine';
  StrPasswordAlphabetHint = 'Use lowercase letters and numbers only. The letter "l" is not allowed.';
  StrPasswordLengthHint = 'Enter all 8 characters.';

  { The window the remote screen is shown in. }
  StrViewerFullScreen = 'Full screen';
  StrViewerWindow = 'Exit full screen';
  StrViewerDisconnect = 'Disconnect';
  StrViewerHideBar = 'Hide toolbar';
  StrViewerShowBar = 'Show toolbar';
  StrViewerNoVideo = 'Waiting for the remote screen...';
  StrViewerActive = 'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop';

  { The development window. }
  StrDiagnosticsCaption = 'LetsAssist - Log';

implementation

end.
