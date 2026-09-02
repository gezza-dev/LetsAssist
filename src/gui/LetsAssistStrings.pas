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

  { The window and its two pages. }
  StrSettingsButton = 'Settings';
  StrBackButton = 'Back';
  StrSettingsHint = 'Diagnostics, monitor selection and settings';
  StrStarting = 'Starting';
  StrReceiveTitle = 'Receive';
  StrCopyIdAndPassword = 'Copy ID and password';
  StrConnectToTitle = 'Connect to';
  StrRemoteIdHint = 'Remote ID or address';
  StrConnectButton = 'Connect';

  { Dialling, and the reasons it does not go anywhere. }
  StrEnterRemoteId = 'Enter the ID or the address of the remote computer';
  StrSessionAlreadyRunning = 'A session is already running: disconnect ' +
    'before connecting to another computer';
  StrOwnNumberDialled = 'That is this computer''s own number: type the ' +
    'other one';
  StrLookingForComputer = 'Looking for computer %s';
  StrRendezvousUnreachable = 'The rendezvous service could not be reached';
  StrNoAnswerFromComputer = 'No answer from computer %s: check that it is ' +
    'switched on and that LetsAssist is open';

  { Proving the password, on both sides. }
  StrTechnicianAskingPassword = 'A technician is asking for the password';
  StrCheckingPassword = 'Checking the password';
  StrPasswordVerified = 'Password verified; looking for the address';
  StrPasswordRefused = 'Password refused';
  StrPasswordRefusedWithReason = 'Password refused: %s';
  StrConnectionAttemptRefused = 'A connection attempt was refused';
  StrTooManyAttempts = 'Too many attempts: waiting %d s';
  StrConnectionCancelled = 'Connection cancelled';
  StrCheckFailed = 'Check failed: %s';
  StrPasswordFormatWrong = 'The password does not have the expected format';

  { The private network. }
  StrPreparingPrivateNetwork = 'Preparing the private network';
  StrNetworkCredentialReceived = 'Network credential received from the ' +
    'technician';
  StrNoSessionKeyCreated = 'No session key was created: %s';
  StrConnectingOverPrivateNetwork = 'Connecting over the private network';
  StrNoSessionRemoteSilent = 'No session: the remote computer did not answer';
  StrNoTechnicianConnected = 'No technician connected';

  { Connecting, and what stops it. }
  StrConnectingTo = 'Connecting to %s';
  StrConnectionFailed = 'Connection failed: %s';
  StrAddressUnusable = 'Address cannot be used: %s';

  { The settings panel. }
  StrMenuGeneral = 'General';
  StrMenuNetwork = 'Network';
  StrMenuDiagnostics = 'Diagnostics';
  StrSaveButton = 'Save';
  StrCheckButton = 'Check';
  StrOpenDiagnosticsButton = 'Open diagnostics';
  StrNetworkPageIntro = 'LetsAssist uses your NetBird account to put the ' +
    'two computers on the same private network. Your credentials stay ' +
    'protected on this machine and are never sent to the rendezvous service.';
  StrSignInMethod = 'Sign-in method';
  StrTokenDescription = 'Used to create a new key for every session, good ' +
    'for one use only. In exchange it needs the Admin role: anyone who ' +
    'stole it would have complete control of the account.';
  StrSetupKeyDescription = 'The ordinary way. Create it in the NetBird ' +
    'panel as a reusable, ephemeral key with a restricted group and a short ' +
    'expiry: the group you give it decides what it is worth if it leaks.';
  StrManagementServer = 'Management server (empty for the NetBird cloud)';
  StrGeneralPageIntro = 'How this computer takes part in a session.';
  StrMonitorCaption = 'Screen to share';
  StrVideoProfileCaption = 'Video quality';
  StrTestModeCaption = 'Test mode: accept a connection and ask for control ' +
    'automatically, without waiting for anyone to click. For development.';
  StrDiagnosticsPageIntro = 'The session log. Everything else that used to ' +
    'be here has moved to the other pages or is gone.';
  StrSavedNoCredential = 'Saved. The chosen method has no key: the two ' +
    'computers will only be able to connect on the same local network.';
  StrSavedWillUseToken = 'Saved. The token will be used to create a new key ' +
    'for every session.';
  StrSavedWillUseSetupKey = 'Saved. The setup key will be used.';
  StrNotSaved = 'Not saved: %s';
  StrCredentialsUnreadable = 'The stored credentials cannot be read on this ' +
    'computer. Enter them again and save.';
  StrCheckNotAvailable = 'Checking is not available yet.';

  { Checking the personal access token. Four sentences that are joined with
    spaces, because which of them apply is decided by what NetBird answers -
    and each is whole on its own. }
  StrCheckAlreadyRunning = 'A check is already running.';
  StrEnterTokenFirst = 'Enter a token to check first.';
  StrCheckDidNotStart = 'The check did not start: %s';
  StrCheckInProgress = 'Checking...';
  StrCheckReportFailed = 'The check failed: %s';
  StrTokenValidForAccount = 'The token is valid for the %s account.';
  StrTokenValid = 'The token is valid.';
  StrTokenCanMint = 'It can create the session keys.';
  StrTokenCannotMint = 'It cannot read the account, so it will probably not ' +
    'be able to create the session keys. An administrator token is needed.';
  StrOpenAccessWarning = 'Warning: the "%s" rule lets every device reach ' +
    'every other one.';

  { Asking for the temporary password. }
  StrPasswordPromptCaption = 'Temporary password';
  StrPasswordPromptConnect = 'Connect';
  StrPasswordPromptCancel = 'Cancel';
  StrPasswordPromptForPeer = 'Enter the temporary password of %s.';
  StrPasswordPromptForRemote = 'Enter the temporary password of the remote ' +
    'computer.';
  StrPasswordAlphabetHint = 'Only lowercase letters and digits are allowed, ' +
    'except the letter l.';
  StrPasswordLengthHint = 'The password is 8 characters long.';

  { The window the remote screen is shown in. }
  StrViewerFullScreen = 'Full screen';
  StrViewerWindow = 'Window';
  StrViewerDisconnect = 'Disconnect';
  StrViewerHideBar = 'Hide the bar';
  StrViewerShowBar = 'Show the bar';
  StrViewerNoVideo = 'No remote video';

  { The development window. }
  StrDiagnosticsCaption = 'LetsAssist - diagnostics';

implementation

end.
