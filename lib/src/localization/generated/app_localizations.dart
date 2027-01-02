import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_da.dart';
import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_hi.dart';
import 'app_localizations_pl.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('da'),
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('hi'),
    Locale('pl'),
    Locale('pt'),
  ];

  /// No description provided for @subscriptionAllApps.
  ///
  /// In en, this message translates to:
  /// **'Access to all apps'**
  String get subscriptionAllApps;

  /// No description provided for @subscriptionHqImages.
  ///
  /// In en, this message translates to:
  /// **'HQ photos straight from the camera'**
  String get subscriptionHqImages;

  /// No description provided for @onboardingHeadline.
  ///
  /// In en, this message translates to:
  /// **'Share moments'**
  String get onboardingHeadline;

  /// No description provided for @onboardingHeadlineHighlight.
  ///
  /// In en, this message translates to:
  /// **'privately.'**
  String get onboardingHeadlineHighlight;

  /// No description provided for @onboardingBody.
  ///
  /// In en, this message translates to:
  /// **'Photos, videos and conversations. A private place to keep up with your friends.'**
  String get onboardingBody;

  /// No description provided for @onboardingFeatureE2e.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encrypted.'**
  String get onboardingFeatureE2e;

  /// No description provided for @onboardingFeatureNoAds.
  ///
  /// In en, this message translates to:
  /// **'No ads and no tracking.'**
  String get onboardingFeatureNoAds;

  /// No description provided for @onboardingRegisterButton.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get onboardingRegisterButton;

  /// No description provided for @registerUsernameSlogan.
  ///
  /// In en, this message translates to:
  /// **'Create\nyour account'**
  String get registerUsernameSlogan;

  /// No description provided for @registerUsernameDecoration.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get registerUsernameDecoration;

  /// No description provided for @registerUsernameLimits.
  ///
  /// In en, this message translates to:
  /// **'At least 3 characters.'**
  String get registerUsernameLimits;

  /// No description provided for @registerUsernameBody.
  ///
  /// In en, this message translates to:
  /// **'Your friends find you by your username. You can change it later.'**
  String get registerUsernameBody;

  /// No description provided for @registerProofOfWorkFailed.
  ///
  /// In en, this message translates to:
  /// **'There was an issue with the captcha test. Please try again.'**
  String get registerProofOfWorkFailed;

  /// No description provided for @registerSubmitButton.
  ///
  /// In en, this message translates to:
  /// **'Register now!'**
  String get registerSubmitButton;

  /// No description provided for @chatsTapToSend.
  ///
  /// In en, this message translates to:
  /// **'Click to send your first image'**
  String get chatsTapToSend;

  /// No description provided for @cameraPreviewSendTo.
  ///
  /// In en, this message translates to:
  /// **'Send to'**
  String get cameraPreviewSendTo;

  /// No description provided for @faceFilterDog.
  ///
  /// In en, this message translates to:
  /// **'Dog'**
  String get faceFilterDog;

  /// No description provided for @faceFilterBigEyes.
  ///
  /// In en, this message translates to:
  /// **'Big eyes'**
  String get faceFilterBigEyes;

  /// No description provided for @faceFilterBigMouth.
  ///
  /// In en, this message translates to:
  /// **'Big mouth'**
  String get faceFilterBigMouth;

  /// No description provided for @faceFilterBeard.
  ///
  /// In en, this message translates to:
  /// **'Beard'**
  String get faceFilterBeard;

  /// No description provided for @faceFilterSunglasses.
  ///
  /// In en, this message translates to:
  /// **'Sunglasses'**
  String get faceFilterSunglasses;

  /// No description provided for @faceFilterFaceSwap.
  ///
  /// In en, this message translates to:
  /// **'Face swap'**
  String get faceFilterFaceSwap;

  /// No description provided for @faceFilterDevil.
  ///
  /// In en, this message translates to:
  /// **'Devil'**
  String get faceFilterDevil;

  /// No description provided for @faceFilterAngel.
  ///
  /// In en, this message translates to:
  /// **'Angel'**
  String get faceFilterAngel;

  /// No description provided for @faceFilterClown.
  ///
  /// In en, this message translates to:
  /// **'Clown'**
  String get faceFilterClown;

  /// No description provided for @faceFilterMakeUp.
  ///
  /// In en, this message translates to:
  /// **'Make-up'**
  String get faceFilterMakeUp;

  /// No description provided for @faceFilterOldAge.
  ///
  /// In en, this message translates to:
  /// **'Old age'**
  String get faceFilterOldAge;

  /// No description provided for @faceFilterRainbow.
  ///
  /// In en, this message translates to:
  /// **'Rainbow'**
  String get faceFilterRainbow;

  /// No description provided for @faceFilterLedVisor.
  ///
  /// In en, this message translates to:
  /// **'LED visor'**
  String get faceFilterLedVisor;

  /// No description provided for @faceFilterNeedsTwoPeople.
  ///
  /// In en, this message translates to:
  /// **'Get two people in the picture'**
  String get faceFilterNeedsTwoPeople;

  /// No description provided for @faceFilterNeedsOneMorePerson.
  ///
  /// In en, this message translates to:
  /// **'One more person is needed'**
  String get faceFilterNeedsOneMorePerson;

  /// No description provided for @faceFilterOpenMouth.
  ///
  /// In en, this message translates to:
  /// **'Open your mouth'**
  String get faceFilterOpenMouth;

  /// No description provided for @cameraPermissionsBody.
  ///
  /// In en, this message translates to:
  /// **'twonly needs access to the camera and microphone.'**
  String get cameraPermissionsBody;

  /// No description provided for @cameraPermissionsRequestButton.
  ///
  /// In en, this message translates to:
  /// **'Request permissions'**
  String get cameraPermissionsRequestButton;

  /// No description provided for @shareImageTitle.
  ///
  /// In en, this message translates to:
  /// **'Share with'**
  String get shareImageTitle;

  /// No description provided for @shareImageBestFriends.
  ///
  /// In en, this message translates to:
  /// **'Best friends'**
  String get shareImageBestFriends;

  /// No description provided for @shareImagePinnedContacts.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get shareImagePinnedContacts;

  /// No description provided for @shareImagedEditorSendImage.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get shareImagedEditorSendImage;

  /// No description provided for @shareImagedEditorShareWith.
  ///
  /// In en, this message translates to:
  /// **'Share with'**
  String get shareImagedEditorShareWith;

  /// No description provided for @shareImagedEditorSaveImage.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get shareImagedEditorSaveImage;

  /// No description provided for @shareImagedEditorSavedImage.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get shareImagedEditorSavedImage;

  /// No description provided for @imageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load this image.'**
  String get imageLoadFailed;

  /// No description provided for @videoLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load this video.'**
  String get videoLoadFailed;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retry;

  /// No description provided for @shareImageSearchAllContacts.
  ///
  /// In en, this message translates to:
  /// **'Search all contacts'**
  String get shareImageSearchAllContacts;

  /// No description provided for @startNewChatSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Name, username or groupname'**
  String get startNewChatSearchHint;

  /// No description provided for @shareImagedSelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get shareImagedSelectAll;

  /// No description provided for @startNewChatTitle.
  ///
  /// In en, this message translates to:
  /// **'Select Contact'**
  String get startNewChatTitle;

  /// No description provided for @startNewChatNewContact.
  ///
  /// In en, this message translates to:
  /// **'New Contact'**
  String get startNewChatNewContact;

  /// No description provided for @shareImageAllUsers.
  ///
  /// In en, this message translates to:
  /// **'All contacts'**
  String get shareImageAllUsers;

  /// No description provided for @shareImageShowArchived.
  ///
  /// In en, this message translates to:
  /// **'Show archived users'**
  String get shareImageShowArchived;

  /// No description provided for @shareImageSendToWidget.
  ///
  /// In en, this message translates to:
  /// **'Send to home-screen widget'**
  String get shareImageSendToWidget;

  /// No description provided for @shareImageWidgetExplainerTitle.
  ///
  /// In en, this message translates to:
  /// **'Send to a widget'**
  String get shareImageWidgetExplainerTitle;

  /// No description provided for @shareImageWidgetExplainerBody.
  ///
  /// In en, this message translates to:
  /// **'Sends the photo straight to your friends\' home-screen widgets. Only friends who allow them can be selected.'**
  String get shareImageWidgetExplainerBody;

  /// No description provided for @shareImageWidgetExplainerDismiss.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get shareImageWidgetExplainerDismiss;

  /// No description provided for @searchUsernameInput.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get searchUsernameInput;

  /// No description provided for @addFriendTitle.
  ///
  /// In en, this message translates to:
  /// **'Add friends'**
  String get addFriendTitle;

  /// No description provided for @searchUserNamePending.
  ///
  /// In en, this message translates to:
  /// **'Request pending'**
  String get searchUserNamePending;

  /// No description provided for @searchUsernameNotFound.
  ///
  /// In en, this message translates to:
  /// **'Username not found'**
  String get searchUsernameNotFound;

  /// No description provided for @searchUsernameTooMany.
  ///
  /// In en, this message translates to:
  /// **'Too many searches. Please try again later or scan your friend\'s QR code.'**
  String get searchUsernameTooMany;

  /// No description provided for @settingsUsernameDiscoverable.
  ///
  /// In en, this message translates to:
  /// **'Findable by username'**
  String get settingsUsernameDiscoverable;

  /// No description provided for @settingsUsernameDiscoverableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'If you turn this off, nobody can find you by your username. You can still be added with your QR code, your shared profile link or through mutual friends.'**
  String get settingsUsernameDiscoverableSubtitle;

  /// No description provided for @unwantedRequestsHintTitle.
  ///
  /// In en, this message translates to:
  /// **'Too many unwanted requests?'**
  String get unwantedRequestsHintTitle;

  /// No description provided for @unwantedRequestsHintBody.
  ///
  /// In en, this message translates to:
  /// **'You can hide from the username search or change your username. Friends can still add you with your QR code.'**
  String get unwantedRequestsHintBody;

  /// No description provided for @unwantedRequestsHintAction.
  ///
  /// In en, this message translates to:
  /// **'Hide from username search'**
  String get unwantedRequestsHintAction;

  /// No description provided for @unwantedRequestsHintChangeUsername.
  ///
  /// In en, this message translates to:
  /// **'Change username'**
  String get unwantedRequestsHintChangeUsername;

  /// No description provided for @unwantedRequestsHintDone.
  ///
  /// In en, this message translates to:
  /// **'You can no longer be found by your username.'**
  String get unwantedRequestsHintDone;

  /// No description provided for @searchUsernameNewFollowerTitle.
  ///
  /// In en, this message translates to:
  /// **'Open requests'**
  String get searchUsernameNewFollowerTitle;

  /// No description provided for @chatListDetailInput.
  ///
  /// In en, this message translates to:
  /// **'Type a message'**
  String get chatListDetailInput;

  /// No description provided for @chatUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This conversation is no longer available.'**
  String get chatUnavailable;

  /// No description provided for @userDeletedAccount.
  ///
  /// In en, this message translates to:
  /// **'The user has deleted their account.'**
  String get userDeletedAccount;

  /// No description provided for @contextMenuUserProfile.
  ///
  /// In en, this message translates to:
  /// **'User profile'**
  String get contextMenuUserProfile;

  /// No description provided for @contextMenuArchiveUser.
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get contextMenuArchiveUser;

  /// No description provided for @contextMenuUndoArchiveUser.
  ///
  /// In en, this message translates to:
  /// **'Undo archiving'**
  String get contextMenuUndoArchiveUser;

  /// No description provided for @contextMenuOpenChat.
  ///
  /// In en, this message translates to:
  /// **'Open chat'**
  String get contextMenuOpenChat;

  /// No description provided for @contextMenuPin.
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get contextMenuPin;

  /// No description provided for @contextMenuUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get contextMenuUnpin;

  /// No description provided for @contextMenuUnmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get contextMenuUnmute;

  /// No description provided for @contextMenuViewAgain.
  ///
  /// In en, this message translates to:
  /// **'View again'**
  String get contextMenuViewAgain;

  /// No description provided for @contextMenuSaveInChat.
  ///
  /// In en, this message translates to:
  /// **'Save in chat'**
  String get contextMenuSaveInChat;

  /// No description provided for @saveInChatFailed.
  ///
  /// In en, this message translates to:
  /// **'The media could not be saved in the chat.'**
  String get saveInChatFailed;

  /// No description provided for @mediaViewerAuthReason.
  ///
  /// In en, this message translates to:
  /// **'Please authenticate to see this twonly!'**
  String get mediaViewerAuthReason;

  /// No description provided for @mediaViewerTwonlyTapToOpen.
  ///
  /// In en, this message translates to:
  /// **'Tap to open your twonly!'**
  String get mediaViewerTwonlyTapToOpen;

  /// No description provided for @messageSendState_Received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get messageSendState_Received;

  /// No description provided for @messageSendState_Opened.
  ///
  /// In en, this message translates to:
  /// **'Opened'**
  String get messageSendState_Opened;

  /// No description provided for @messageSendState_Send.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get messageSendState_Send;

  /// No description provided for @messageSendState_Delivered.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get messageSendState_Delivered;

  /// No description provided for @messageSendState_Sending.
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get messageSendState_Sending;

  /// No description provided for @messageSendState_TapToLoad.
  ///
  /// In en, this message translates to:
  /// **'Tap to load'**
  String get messageSendState_TapToLoad;

  /// No description provided for @messageSendState_Loading.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get messageSendState_Loading;

  /// No description provided for @messageStoredInGallery.
  ///
  /// In en, this message translates to:
  /// **'Stored in gallery'**
  String get messageStoredInGallery;

  /// No description provided for @messageReopened.
  ///
  /// In en, this message translates to:
  /// **'Re-opened'**
  String get messageReopened;

  /// No description provided for @imageEditorDrawOk.
  ///
  /// In en, this message translates to:
  /// **'Take drawing'**
  String get imageEditorDrawOk;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsChats.
  ///
  /// In en, this message translates to:
  /// **'Chats, flames & camera'**
  String get settingsChats;

  /// No description provided for @settingsPreSelectedReactions.
  ///
  /// In en, this message translates to:
  /// **'Quick reactions'**
  String get settingsPreSelectedReactions;

  /// No description provided for @settingsAutomaticallyMarkEqualMediaFilesAsOpenedTitle.
  ///
  /// In en, this message translates to:
  /// **'Mark duplicates as opened'**
  String get settingsAutomaticallyMarkEqualMediaFilesAsOpenedTitle;

  /// No description provided for @settingsAutomaticallyMarkEqualMediaFilesAsOpenedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'If you receive the same media in multiple chats, opening one marks all others as opened.'**
  String get settingsAutomaticallyMarkEqualMediaFilesAsOpenedSubtitle;

  /// No description provided for @settingsPreSelectedReactionsError.
  ///
  /// In en, this message translates to:
  /// **'A maximum of 12 reactions can be selected.'**
  String get settingsPreSelectedReactionsError;

  /// No description provided for @settingsProfile.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get settingsProfile;

  /// No description provided for @settingsStorageData.
  ///
  /// In en, this message translates to:
  /// **'Storage & downloads'**
  String get settingsStorageData;

  /// No description provided for @settingsMemories.
  ///
  /// In en, this message translates to:
  /// **'Memories'**
  String get settingsMemories;

  /// No description provided for @settingsMemoriesSectionSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get settingsMemoriesSectionSaving;

  /// No description provided for @memoryDetailsTitle.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get memoryDetailsTitle;

  /// No description provided for @memoryDetailsCapturedAt.
  ///
  /// In en, this message translates to:
  /// **'Captured'**
  String get memoryDetailsCapturedAt;

  /// No description provided for @memoryDetailsLocation.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get memoryDetailsLocation;

  /// No description provided for @memoryDetailsLocationPending.
  ///
  /// In en, this message translates to:
  /// **'Finding capture location…'**
  String get memoryDetailsLocationPending;

  /// No description provided for @memoryDetailsNoLocation.
  ///
  /// In en, this message translates to:
  /// **'No location recorded'**
  String get memoryDetailsNoLocation;

  /// No description provided for @memoryDetailsOpenMap.
  ///
  /// In en, this message translates to:
  /// **'Open in map'**
  String get memoryDetailsOpenMap;

  /// No description provided for @memoryDetailsSavedInChats.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Saved in chat} other{Saved in chats}}'**
  String memoryDetailsSavedInChats(int count);

  /// No description provided for @hideChatMemoriesTitle.
  ///
  /// In en, this message translates to:
  /// **'Hide Memories saved in chats'**
  String get hideChatMemoriesTitle;

  /// No description provided for @hideChatMemoriesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Memories that are saved in a chat only appear in that chat, not in the Memories tab.'**
  String get hideChatMemoriesSubtitle;

  /// No description provided for @memoryLocationTitle.
  ///
  /// In en, this message translates to:
  /// **'Store location in Memories'**
  String get memoryLocationTitle;

  /// No description provided for @memoryLocationSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Capture coordinates for Memories and gallery exports. These coordinates are never sent to contacts.'**
  String get memoryLocationSubtitle;

  /// No description provided for @liveLocationMenu.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get liveLocationMenu;

  /// No description provided for @memoriesMenu.
  ///
  /// In en, this message translates to:
  /// **'Memories'**
  String get memoriesMenu;

  /// No description provided for @homeNavChats.
  ///
  /// In en, this message translates to:
  /// **'Chats'**
  String get homeNavChats;

  /// No description provided for @homeNavCamera.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get homeNavCamera;

  /// No description provided for @homeNavMemories.
  ///
  /// In en, this message translates to:
  /// **'Memories'**
  String get homeNavMemories;

  /// No description provided for @homeNewChat.
  ///
  /// In en, this message translates to:
  /// **'New chat'**
  String get homeNewChat;

  /// No description provided for @memoriesLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The memory could not be loaded.'**
  String get memoriesLoadFailed;

  /// No description provided for @liveLocationTitle.
  ///
  /// In en, this message translates to:
  /// **'Live location'**
  String get liveLocationTitle;

  /// No description provided for @liveLocationExplanation.
  ///
  /// In en, this message translates to:
  /// **'Share your current location in this chat. Everyone in this group can see it and your last few positions, so they can tell which way you are heading. When sharing ends, only your last location is kept.'**
  String get liveLocationExplanation;

  /// No description provided for @liveLocationDuration.
  ///
  /// In en, this message translates to:
  /// **'Share for'**
  String get liveLocationDuration;

  /// No description provided for @liveLocationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 minute} other{{count} minutes}}'**
  String liveLocationMinutes(int count);

  /// No description provided for @liveLocationHours.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 hour} other{{count} hours}}'**
  String liveLocationHours(int count);

  /// No description provided for @liveLocationHoursMinutes.
  ///
  /// In en, this message translates to:
  /// **'{hours} h {minutes} min'**
  String liveLocationHoursMinutes(int hours, int minutes);

  /// No description provided for @liveLocationCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get liveLocationCustom;

  /// No description provided for @liveLocationStart.
  ///
  /// In en, this message translates to:
  /// **'Start sharing'**
  String get liveLocationStart;

  /// No description provided for @liveLocationStop.
  ///
  /// In en, this message translates to:
  /// **'Stop sharing'**
  String get liveLocationStop;

  /// No description provided for @liveLocationAlreadySharing.
  ///
  /// In en, this message translates to:
  /// **'Your location is already being shared in this chat.'**
  String get liveLocationAlreadySharing;

  /// No description provided for @liveLocationNotificationBody.
  ///
  /// In en, this message translates to:
  /// **'Your current location is being shared. Tap Stop sharing to end it.'**
  String get liveLocationNotificationBody;

  /// No description provided for @liveLocationStartFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not start sharing. Allow location and notifications, then try again.'**
  String get liveLocationStartFailed;

  /// No description provided for @liveLocationNotificationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow notifications'**
  String get liveLocationNotificationsTitle;

  /// No description provided for @liveLocationNotificationsBody.
  ///
  /// In en, this message translates to:
  /// **'While you share your location, twonly shows a notification. Your phone needs it to keep sharing in the background, and you can stop sharing from it at any time.'**
  String get liveLocationNotificationsBody;

  /// No description provided for @liveLocationNotificationsAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get liveLocationNotificationsAllow;

  /// No description provided for @liveLocationNotificationsSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get liveLocationNotificationsSettings;

  /// No description provided for @liveLocationNotificationsDenied.
  ///
  /// In en, this message translates to:
  /// **'Live location needs notifications. You can allow them in the settings.'**
  String get liveLocationNotificationsDenied;

  /// No description provided for @liveLocationDisabledTitle.
  ///
  /// In en, this message translates to:
  /// **'Location is turned off'**
  String get liveLocationDisabledTitle;

  /// No description provided for @liveLocationDisabledBody.
  ///
  /// In en, this message translates to:
  /// **'Turn on location on your phone so twonly can find where you are.'**
  String get liveLocationDisabledBody;

  /// No description provided for @liveLocationStopFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not stop sharing. Please try again.'**
  String get liveLocationStopFailed;

  /// No description provided for @liveLocationWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for location…'**
  String get liveLocationWaiting;

  /// No description provided for @liveLocationEnded.
  ///
  /// In en, this message translates to:
  /// **'Location sharing ended'**
  String get liveLocationEnded;

  /// No description provided for @liveLocationShowOwn.
  ///
  /// In en, this message translates to:
  /// **'Show my location'**
  String get liveLocationShowOwn;

  /// No description provided for @liveLocationFollow.
  ///
  /// In en, this message translates to:
  /// **'Follow shared location'**
  String get liveLocationFollow;

  /// No description provided for @liveLocationOwnUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Allow precise location to see where you are on the map.'**
  String get liveLocationOwnUnavailable;

  /// No description provided for @navigateTo.
  ///
  /// In en, this message translates to:
  /// **'Navigate'**
  String get navigateTo;

  /// No description provided for @navigationAppUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No navigation app could open this location.'**
  String get navigationAppUnavailable;

  /// No description provided for @liveLocationLive.
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get liveLocationLive;

  /// No description provided for @liveLocationYours.
  ///
  /// In en, this message translates to:
  /// **'Your live location'**
  String get liveLocationYours;

  /// No description provided for @liveLocationUpdatedJustNow.
  ///
  /// In en, this message translates to:
  /// **'updated just now'**
  String get liveLocationUpdatedJustNow;

  /// No description provided for @liveLocationUpdatedSecondsAgo.
  ///
  /// In en, this message translates to:
  /// **'updated {count} s ago'**
  String liveLocationUpdatedSecondsAgo(int count);

  /// No description provided for @liveLocationUpdatedMinutesAgo.
  ///
  /// In en, this message translates to:
  /// **'updated {count} min ago'**
  String liveLocationUpdatedMinutesAgo(int count);

  /// No description provided for @liveLocationUpdatedAt.
  ///
  /// In en, this message translates to:
  /// **'updated at {time}'**
  String liveLocationUpdatedAt(String time);

  /// No description provided for @liveLocationUntil.
  ///
  /// In en, this message translates to:
  /// **'Until {time} · {remaining} left'**
  String liveLocationUntil(String time, String remaining);

  /// No description provided for @liveLocationDistance.
  ///
  /// In en, this message translates to:
  /// **'{distance} away'**
  String liveLocationDistance(String distance);

  /// No description provided for @liveLocationLastUpdate.
  ///
  /// In en, this message translates to:
  /// **'Last update: {time}'**
  String liveLocationLastUpdate(String time);

  /// No description provided for @includeMediaLocation.
  ///
  /// In en, this message translates to:
  /// **'Include location'**
  String get includeMediaLocation;

  /// No description provided for @locationFilterTitle.
  ///
  /// In en, this message translates to:
  /// **'Location filter'**
  String get locationFilterTitle;

  /// No description provided for @locationFilterSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Adds a camera filter with a map of where you are. Your location is sent only with media you send using this filter.'**
  String get locationFilterSubtitle;

  /// No description provided for @locationFilterSearching.
  ///
  /// In en, this message translates to:
  /// **'Finding your location…'**
  String get locationFilterSearching;

  /// No description provided for @locationFilterUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Location not found'**
  String get locationFilterUnavailable;

  /// No description provided for @photoLocationTakenAt.
  ///
  /// In en, this message translates to:
  /// **'Location at {time}'**
  String photoLocationTakenAt(String time);

  /// No description provided for @memoryLocationPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Precise location access was not granted. The setting remains disabled.'**
  String get memoryLocationPermissionDenied;

  /// No description provided for @settingsStorageDataStoreInGTitle.
  ///
  /// In en, this message translates to:
  /// **'Save copy to system gallery'**
  String get settingsStorageDataStoreInGTitle;

  /// No description provided for @settingsStorageDataStoreInGSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Also keep saved memories in your device\'s gallery.'**
  String get settingsStorageDataStoreInGSubtitle;

  /// No description provided for @settingsStorageDataMediaAutoDownload.
  ///
  /// In en, this message translates to:
  /// **'Media auto-download'**
  String get settingsStorageDataMediaAutoDownload;

  /// No description provided for @settingsStorageDataAutoDownMobile.
  ///
  /// In en, this message translates to:
  /// **'When using mobile data'**
  String get settingsStorageDataAutoDownMobile;

  /// No description provided for @settingsStorageDataAutoDownWifi.
  ///
  /// In en, this message translates to:
  /// **'When using WI-FI'**
  String get settingsStorageDataAutoDownWifi;

  /// No description provided for @settingsStorageManageTitle.
  ///
  /// In en, this message translates to:
  /// **'Manage storage'**
  String get settingsStorageManageTitle;

  /// No description provided for @settingsStorageUsed.
  ///
  /// In en, this message translates to:
  /// **'Storage used'**
  String get settingsStorageUsed;

  /// No description provided for @settingsStorageImages.
  ///
  /// In en, this message translates to:
  /// **'Images'**
  String get settingsStorageImages;

  /// No description provided for @settingsStorageVideos.
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get settingsStorageVideos;

  /// No description provided for @settingsStorageGifs.
  ///
  /// In en, this message translates to:
  /// **'GIFs'**
  String get settingsStorageGifs;

  /// No description provided for @settingsProfileCustomizeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Customize your avatar'**
  String get settingsProfileCustomizeAvatar;

  /// No description provided for @settingsProfileEditDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Displayname'**
  String get settingsProfileEditDisplayName;

  /// No description provided for @settingsProfileEditDisplayNameNew.
  ///
  /// In en, this message translates to:
  /// **'New Displayname'**
  String get settingsProfileEditDisplayNameNew;

  /// No description provided for @settingsAccount.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get settingsAccount;

  /// No description provided for @settingsSubscription.
  ///
  /// In en, this message translates to:
  /// **'Subscription'**
  String get settingsSubscription;

  /// No description provided for @settingsAppearance.
  ///
  /// In en, this message translates to:
  /// **'Design & language'**
  String get settingsAppearance;

  /// No description provided for @settingsPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy & Security'**
  String get settingsPrivacy;

  /// No description provided for @settingsPrivacyBlockUsers.
  ///
  /// In en, this message translates to:
  /// **'Blocked contacts'**
  String get settingsPrivacyBlockUsers;

  /// No description provided for @settingsPrivacyLocation.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get settingsPrivacyLocation;

  /// No description provided for @settingsPrivacyBlockUsersDesc.
  ///
  /// In en, this message translates to:
  /// **'Blocked contacts will not be able to communicate with you. You can unblock a blocked contact at any time.'**
  String get settingsPrivacyBlockUsersDesc;

  /// No description provided for @settingsPrivacyBlockUsersCount.
  ///
  /// In en, this message translates to:
  /// **'{len} contact(s)'**
  String settingsPrivacyBlockUsersCount(Object len);

  /// No description provided for @publicProfilePrivacyTitle.
  ///
  /// In en, this message translates to:
  /// **'Public Profile'**
  String get publicProfilePrivacyTitle;

  /// No description provided for @publicProfilePrivacyDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose who can see information about your profile.'**
  String get publicProfilePrivacyDescription;

  /// No description provided for @publicProfileTwonlyScore.
  ///
  /// In en, this message translates to:
  /// **'twonly Score'**
  String get publicProfileTwonlyScore;

  /// No description provided for @contactTwonlyScoreDescription.
  ///
  /// In en, this message translates to:
  /// **'The twonly Score reflects a person\'s activity on twonly. It is calculated from several factors, such as how many photos and videos they send and receive.'**
  String get contactTwonlyScoreDescription;

  /// No description provided for @twonlyScoreRankLabel.
  ///
  /// In en, this message translates to:
  /// **'among your contacts'**
  String get twonlyScoreRankLabel;

  /// No description provided for @twonlyScoreRankHint.
  ///
  /// In en, this message translates to:
  /// **'The rank compares this score with your other contacts.'**
  String get twonlyScoreRankHint;

  /// No description provided for @contactJoinedToday.
  ///
  /// In en, this message translates to:
  /// **'Joined today'**
  String get contactJoinedToday;

  /// No description provided for @contactJoinedDaysAgo.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, =1{Joined 1 day ago} other{Joined {days} days ago}}'**
  String contactJoinedDaysAgo(num days);

  /// No description provided for @contactJoinedMonthsAgo.
  ///
  /// In en, this message translates to:
  /// **'{months, plural, =1{Joined 1 month ago} other{Joined {months} months ago}}'**
  String contactJoinedMonthsAgo(num months);

  /// No description provided for @contactJoinedYearsAgo.
  ///
  /// In en, this message translates to:
  /// **'{years, plural, =1{Joined 1 year ago} other{Joined {years} years ago}}'**
  String contactJoinedYearsAgo(num years);

  /// No description provided for @privacyVisibilityNobody.
  ///
  /// In en, this message translates to:
  /// **'Nobody'**
  String get privacyVisibilityNobody;

  /// No description provided for @privacyVisibilityOnlyContacts.
  ///
  /// In en, this message translates to:
  /// **'Only Contacts'**
  String get privacyVisibilityOnlyContacts;

  /// No description provided for @privacyVisibilityEveryone.
  ///
  /// In en, this message translates to:
  /// **'Everyone'**
  String get privacyVisibilityEveryone;

  /// No description provided for @settingsNotification.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get settingsNotification;

  /// No description provided for @settingsNotifyPermission.
  ///
  /// In en, this message translates to:
  /// **'Notification permissions'**
  String get settingsNotifyPermission;

  /// No description provided for @settingsNotifyPermissionDesc.
  ///
  /// In en, this message translates to:
  /// **'Open your phone’s settings to manage notification permissions.'**
  String get settingsNotifyPermissionDesc;

  /// No description provided for @settingsNotifyPollTitle.
  ///
  /// In en, this message translates to:
  /// **'Check for new messages periodically'**
  String get settingsNotifyPollTitle;

  /// No description provided for @settingsNotifyPollSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Without Google services, check for new messages about every {minutes} minutes when connected to the internet. Messages and notifications will be delayed.'**
  String settingsNotifyPollSubtitle(int minutes);

  /// No description provided for @settingsNotifyPollWarning.
  ///
  /// In en, this message translates to:
  /// **'Without Google services, twonly cannot receive instant push notifications. It will check for new messages about every {minutes} minutes when internet is available. Messages and notifications will be delayed. When your phone is idle or limits background activity, checks can take several hours.'**
  String settingsNotifyPollWarning(int minutes);

  /// No description provided for @settingsNotifyPollBatteryTitle.
  ///
  /// In en, this message translates to:
  /// **'Battery optimization'**
  String get settingsNotifyPollBatteryTitle;

  /// No description provided for @settingsNotifyPollBatteryHelp.
  ///
  /// In en, this message translates to:
  /// **'For more reliable checks, disable battery optimization for twonly. In the system list, choose All apps if needed, find twonly, and select Don’t optimize. Android may still delay checks.'**
  String get settingsNotifyPollBatteryHelp;

  /// No description provided for @settingsNotifyPollBatteryActive.
  ///
  /// In en, this message translates to:
  /// **'Battery optimization: active'**
  String get settingsNotifyPollBatteryActive;

  /// No description provided for @settingsNotifyPollBatteryDisabled.
  ///
  /// In en, this message translates to:
  /// **'Battery optimization: disabled'**
  String get settingsNotifyPollBatteryDisabled;

  /// No description provided for @settingsNotifyPollRestrictedTitle.
  ///
  /// In en, this message translates to:
  /// **'Background activity is restricted'**
  String get settingsNotifyPollRestrictedTitle;

  /// No description provided for @settingsNotifyPollRestrictedHelp.
  ///
  /// In en, this message translates to:
  /// **'Android is blocking background checks. Open twonly’s app settings and allow background battery usage.'**
  String get settingsNotifyPollRestrictedHelp;

  /// No description provided for @settingsNotifyPollOpenSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get settingsNotifyPollOpenSettings;

  /// No description provided for @settingsNotifyPollLater.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get settingsNotifyPollLater;

  /// No description provided for @settingsNotifyResetTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset notification tokens'**
  String get settingsNotifyResetTitle;

  /// No description provided for @settingsNotifyResetTitleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Reset your notification tokens if you have problems receiving push notifications.'**
  String get settingsNotifyResetTitleSubtitle;

  /// No description provided for @settingsNotifyResetTitleReset.
  ///
  /// In en, this message translates to:
  /// **'Notification connection renewed'**
  String get settingsNotifyResetTitleReset;

  /// No description provided for @settingsNotifyResetTitleResetDesc.
  ///
  /// In en, this message translates to:
  /// **'If notifications still do not arrive, contact us under Settings > Help & information. You can attach a diagnostic log there.'**
  String get settingsNotifyResetTitleResetDesc;

  /// No description provided for @settingsHelp.
  ///
  /// In en, this message translates to:
  /// **'Help & information'**
  String get settingsHelp;

  /// No description provided for @settingsHelpDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Diagnostic protocol'**
  String get settingsHelpDiagnostics;

  /// No description provided for @settingsHelpFAQ.
  ///
  /// In en, this message translates to:
  /// **'FAQ'**
  String get settingsHelpFAQ;

  /// No description provided for @settingsHelpContactUs.
  ///
  /// In en, this message translates to:
  /// **'Contact us'**
  String get settingsHelpContactUs;

  /// No description provided for @settingsHelpVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get settingsHelpVersion;

  /// No description provided for @settingsHelpLicenses.
  ///
  /// In en, this message translates to:
  /// **'Licenses (Source-Code)'**
  String get settingsHelpLicenses;

  /// No description provided for @settingsHelpCredits.
  ///
  /// In en, this message translates to:
  /// **'Licenses (Images)'**
  String get settingsHelpCredits;

  /// No description provided for @settingsHelpImprint.
  ///
  /// In en, this message translates to:
  /// **'Imprint & Privacy Policy'**
  String get settingsHelpImprint;

  /// No description provided for @contactUsFaq.
  ///
  /// In en, this message translates to:
  /// **'Have you read our FAQ yet?'**
  String get contactUsFaq;

  /// No description provided for @contactUsSelectOption.
  ///
  /// In en, this message translates to:
  /// **'Please select an option'**
  String get contactUsSelectOption;

  /// No description provided for @contactUsReason.
  ///
  /// In en, this message translates to:
  /// **'Tell us why you\'re reaching out'**
  String get contactUsReason;

  /// No description provided for @contactUsMessage.
  ///
  /// In en, this message translates to:
  /// **'If you want to receive an answer, please add your e-mail address so we can contact you.'**
  String get contactUsMessage;

  /// No description provided for @contactUsYourMessage.
  ///
  /// In en, this message translates to:
  /// **'Your message'**
  String get contactUsYourMessage;

  /// No description provided for @contactUsMessageTitle.
  ///
  /// In en, this message translates to:
  /// **'Tell us what\'s going on'**
  String get contactUsMessageTitle;

  /// No description provided for @contactUsReasonNotWorking.
  ///
  /// In en, this message translates to:
  /// **'Something\'s not working'**
  String get contactUsReasonNotWorking;

  /// No description provided for @contactUsReasonFeatureRequest.
  ///
  /// In en, this message translates to:
  /// **'Feature request'**
  String get contactUsReasonFeatureRequest;

  /// No description provided for @contactUsReasonQuestion.
  ///
  /// In en, this message translates to:
  /// **'Question'**
  String get contactUsReasonQuestion;

  /// No description provided for @contactUsReasonFeedback.
  ///
  /// In en, this message translates to:
  /// **'Feedback'**
  String get contactUsReasonFeedback;

  /// No description provided for @contactUsReasonOther.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get contactUsReasonOther;

  /// No description provided for @contactUsIncludeLog.
  ///
  /// In en, this message translates to:
  /// **'Include debug log'**
  String get contactUsIncludeLog;

  /// No description provided for @contactUsWhatsThat.
  ///
  /// In en, this message translates to:
  /// **'What\'s that?'**
  String get contactUsWhatsThat;

  /// No description provided for @contactUsLastWarning.
  ///
  /// In en, this message translates to:
  /// **'This are the information\'s which will be send to us. Please verify them and then press submit.'**
  String get contactUsLastWarning;

  /// No description provided for @contactUsSuccess.
  ///
  /// In en, this message translates to:
  /// **'Feedback submitted successfully!'**
  String get contactUsSuccess;

  /// No description provided for @hideNewsIcon.
  ///
  /// In en, this message translates to:
  /// **'Hide News Icon'**
  String get hideNewsIcon;

  /// No description provided for @settingsHelpTerms.
  ///
  /// In en, this message translates to:
  /// **'Terms of Service'**
  String get settingsHelpTerms;

  /// No description provided for @settingsAppearanceTheme.
  ///
  /// In en, this message translates to:
  /// **'Light / dark mode'**
  String get settingsAppearanceTheme;

  /// No description provided for @settingsAppearanceLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsAppearanceLanguage;

  /// No description provided for @settingsAccountDeleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get settingsAccountDeleteAccount;

  /// No description provided for @settingsAccountDeleteAccountNoBallance.
  ///
  /// In en, this message translates to:
  /// **'Once you delete your account, there is no going back.'**
  String get settingsAccountDeleteAccountNoBallance;

  /// No description provided for @settingsAccountDeleteModalTitle.
  ///
  /// In en, this message translates to:
  /// **'Are you sure?'**
  String get settingsAccountDeleteModalTitle;

  /// No description provided for @settingsAccountDeleteModalBody.
  ///
  /// In en, this message translates to:
  /// **'Your account will be deleted. There is no change to restore it.'**
  String get settingsAccountDeleteModalBody;

  /// No description provided for @verifyUserIdentity.
  ///
  /// In en, this message translates to:
  /// **'Verify {username}\'s identity'**
  String verifyUserIdentity(Object username);

  /// No description provided for @inChatContactNotVerified.
  ///
  /// In en, this message translates to:
  /// **'Contact not verified.'**
  String get inChatContactNotVerified;

  /// No description provided for @groupMembersNotVerified.
  ///
  /// In en, this message translates to:
  /// **'{count} members are not verified.'**
  String groupMembersNotVerified(Object count);

  /// No description provided for @userVerifiedTitle.
  ///
  /// In en, this message translates to:
  /// **'Contact verified'**
  String get userVerifiedTitle;

  /// No description provided for @scanUserQrCode.
  ///
  /// In en, this message translates to:
  /// **'Scan {username}\'s QR code'**
  String scanUserQrCode(Object username);

  /// No description provided for @openOwnQrCode.
  ///
  /// In en, this message translates to:
  /// **'Open your own QR code'**
  String get openOwnQrCode;

  /// No description provided for @contactVerifiedBy.
  ///
  /// In en, this message translates to:
  /// **'Verified by {username}'**
  String contactVerifiedBy(Object username);

  /// No description provided for @contactSharedByUnknown.
  ///
  /// In en, this message translates to:
  /// **'Shared by a verified contact (username not available)'**
  String get contactSharedByUnknown;

  /// No description provided for @verificationTypeQrScanned.
  ///
  /// In en, this message translates to:
  /// **'You scanned their QR code.'**
  String get verificationTypeQrScanned;

  /// No description provided for @verificationTypeSecretQrToken.
  ///
  /// In en, this message translates to:
  /// **'{username} has scanned your QR code.'**
  String verificationTypeSecretQrToken(Object username);

  /// No description provided for @verificationTypeLink.
  ///
  /// In en, this message translates to:
  /// **'Verified via link.'**
  String get verificationTypeLink;

  /// No description provided for @verificationTypeManual.
  ///
  /// In en, this message translates to:
  /// **'Safety number compared manually.'**
  String get verificationTypeManual;

  /// No description provided for @verificationTypeMigratedFromOldVersion.
  ///
  /// In en, this message translates to:
  /// **'Migrated from old version.'**
  String get verificationTypeMigratedFromOldVersion;

  /// No description provided for @contactViewMessage.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get contactViewMessage;

  /// No description provided for @contactNickname.
  ///
  /// In en, this message translates to:
  /// **'Nickname'**
  String get contactNickname;

  /// No description provided for @contactNicknameNew.
  ///
  /// In en, this message translates to:
  /// **'New nickname'**
  String get contactNicknameNew;

  /// No description provided for @contactBlock.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get contactBlock;

  /// No description provided for @contactMuteNotifications.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get contactMuteNotifications;

  /// No description provided for @contactTroubleshoot.
  ///
  /// In en, this message translates to:
  /// **'Troubleshoot connection'**
  String get contactTroubleshoot;

  /// No description provided for @contactResetSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset connection with {username}?'**
  String contactResetSessionTitle(String username);

  /// No description provided for @contactResetSessionBody.
  ///
  /// In en, this message translates to:
  /// **'twonly will remove the current encrypted connection and establish a new one. Messages currently in transit may be lost.'**
  String get contactResetSessionBody;

  /// No description provided for @contactResetSessionConfirm.
  ///
  /// In en, this message translates to:
  /// **'Reset connection'**
  String get contactResetSessionConfirm;

  /// No description provided for @contactResetSessionSuccess.
  ///
  /// In en, this message translates to:
  /// **'The encrypted connection with {username} was re-established.'**
  String contactResetSessionSuccess(String username);

  /// No description provided for @contactResetSessionFailed.
  ///
  /// In en, this message translates to:
  /// **'The connection could not be reset. Check your internet connection and try again.'**
  String get contactResetSessionFailed;

  /// No description provided for @contactBlockTitle.
  ///
  /// In en, this message translates to:
  /// **'Block {username}'**
  String contactBlockTitle(Object username);

  /// No description provided for @contactBlockBody.
  ///
  /// In en, this message translates to:
  /// **'A blocked contact will no longer be able to send you messages and their profile will be hidden from view. To unblock a contact, simply navigate to Settings > Privacy > Blocked Contacts.'**
  String get contactBlockBody;

  /// No description provided for @contactRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove contact'**
  String get contactRemove;

  /// No description provided for @contactRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {username}'**
  String contactRemoveTitle(Object username);

  /// No description provided for @contactRemoveBody.
  ///
  /// In en, this message translates to:
  /// **'The contact and your direct chat will be permanently deleted. If the contact sends you a new message, you will have to accept them again first.'**
  String get contactRemoveBody;

  /// No description provided for @contactRemoveSharedGroups.
  ///
  /// In en, this message translates to:
  /// **'You are still in these groups together: {groups}. The contact stays visible there.'**
  String contactRemoveSharedGroups(Object groups);

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @finishSetup.
  ///
  /// In en, this message translates to:
  /// **'Complete setup'**
  String get finishSetup;

  /// No description provided for @submit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get submit;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @disable.
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get disable;

  /// No description provided for @enable.
  ///
  /// In en, this message translates to:
  /// **'Enable'**
  String get enable;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @now.
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get now;

  /// No description provided for @you.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get you;

  /// No description provided for @minutesShort.
  ///
  /// In en, this message translates to:
  /// **'min.'**
  String get minutesShort;

  /// No description provided for @image.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get image;

  /// No description provided for @video.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get video;

  /// No description provided for @react.
  ///
  /// In en, this message translates to:
  /// **'React'**
  String get react;

  /// No description provided for @reply.
  ///
  /// In en, this message translates to:
  /// **'Reply'**
  String get reply;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @info.
  ///
  /// In en, this message translates to:
  /// **'Info'**
  String get info;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'Ok'**
  String get ok;

  /// No description provided for @switchFrontAndBackCamera.
  ///
  /// In en, this message translates to:
  /// **'Switch between front and back camera.'**
  String get switchFrontAndBackCamera;

  /// No description provided for @addTextItem.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get addTextItem;

  /// No description provided for @protectAsARealTwonly.
  ///
  /// In en, this message translates to:
  /// **'Send as real twonly!'**
  String get protectAsARealTwonly;

  /// No description provided for @addDrawing.
  ///
  /// In en, this message translates to:
  /// **'Drawing'**
  String get addDrawing;

  /// No description provided for @addEmoji.
  ///
  /// In en, this message translates to:
  /// **'Emoji'**
  String get addEmoji;

  /// No description provided for @drawingColorPicker.
  ///
  /// In en, this message translates to:
  /// **'Pick color from image'**
  String get drawingColorPicker;

  /// No description provided for @createStickerFromImage.
  ///
  /// In en, this message translates to:
  /// **'Create sticker from image'**
  String get createStickerFromImage;

  /// No description provided for @stickerSelectionHint.
  ///
  /// In en, this message translates to:
  /// **'Move or resize the frame around the part you want as a sticker.'**
  String get stickerSelectionHint;

  /// No description provided for @stickerCreating.
  ///
  /// In en, this message translates to:
  /// **'Creating sticker…'**
  String get stickerCreating;

  /// No description provided for @toggleFlashLight.
  ///
  /// In en, this message translates to:
  /// **'Toggle the flash light'**
  String get toggleFlashLight;

  /// No description provided for @toggleHqImages.
  ///
  /// In en, this message translates to:
  /// **'Toggle HQ photos'**
  String get toggleHqImages;

  /// No description provided for @toggleDualCamera.
  ///
  /// In en, this message translates to:
  /// **'Toggle dual camera'**
  String get toggleDualCamera;

  /// No description provided for @dualCameraFailed.
  ///
  /// In en, this message translates to:
  /// **'The dual camera could not start, so one camera is used.'**
  String get dualCameraFailed;

  /// No description provided for @userFoundBody.
  ///
  /// In en, this message translates to:
  /// **'Do you want to connect with {username}?'**
  String userFoundBody(String username);

  /// No description provided for @addContactSheetBody.
  ///
  /// In en, this message translates to:
  /// **'Send {username} a friend request. Once they accept, you can chat and share pictures, end-to-end encrypted.'**
  String addContactSheetBody(String username);

  /// No description provided for @addContactSendRequest.
  ///
  /// In en, this message translates to:
  /// **'Send request'**
  String get addContactSendRequest;

  /// No description provided for @searchUsernameIsSelf.
  ///
  /// In en, this message translates to:
  /// **'That is your own username'**
  String get searchUsernameIsSelf;

  /// No description provided for @searchUsernameAlreadyFriend.
  ///
  /// In en, this message translates to:
  /// **'{username} is already your friend'**
  String searchUsernameAlreadyFriend(String username);

  /// No description provided for @searchUsernameAlreadyRequested.
  ///
  /// In en, this message translates to:
  /// **'You already sent {username} a request'**
  String searchUsernameAlreadyRequested(String username);

  /// No description provided for @searchUsernameRequestedYou.
  ///
  /// In en, this message translates to:
  /// **'{username} already sent you a request. You can accept it below.'**
  String searchUsernameRequestedYou(String username);

  /// No description provided for @addFriendActionShare.
  ///
  /// In en, this message translates to:
  /// **'Share profile'**
  String get addFriendActionShare;

  /// No description provided for @addFriendActionMyQr.
  ///
  /// In en, this message translates to:
  /// **'My QR code'**
  String get addFriendActionMyQr;

  /// No description provided for @addFriendActionScan.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code'**
  String get addFriendActionScan;

  /// No description provided for @addFriendEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Find your friends'**
  String get addFriendEmptyTitle;

  /// No description provided for @addFriendEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Search for a username, scan a QR code or share your profile. Requests and suggestions will show up here.'**
  String get addFriendEmptyBody;

  /// No description provided for @openRequestsIncomingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Wants to add you as a friend'**
  String get openRequestsIncomingSubtitle;

  /// No description provided for @contactActionDecline.
  ///
  /// In en, this message translates to:
  /// **'Decline'**
  String get contactActionDecline;

  /// No description provided for @friendSuggestionsHide.
  ///
  /// In en, this message translates to:
  /// **'Hide suggestion'**
  String get friendSuggestionsHide;

  /// No description provided for @errorInternalError.
  ///
  /// In en, this message translates to:
  /// **'The server is currently not available. Please try again later.'**
  String get errorInternalError;

  /// No description provided for @errorInvalidInvitationCode.
  ///
  /// In en, this message translates to:
  /// **'The invitation code you provided is invalid. Please check the code and try again.'**
  String get errorInvalidInvitationCode;

  /// No description provided for @errorUsernameAlreadyTaken.
  ///
  /// In en, this message translates to:
  /// **'The username is already taken.'**
  String get errorUsernameAlreadyTaken;

  /// No description provided for @errorUsernameNotValid.
  ///
  /// In en, this message translates to:
  /// **'The username you provided does not meet the required criteria. Please choose a valid username.'**
  String get errorUsernameNotValid;

  /// No description provided for @errorNotEnoughCredit.
  ///
  /// In en, this message translates to:
  /// **'You do not have enough twonly-credit.'**
  String get errorNotEnoughCredit;

  /// No description provided for @errorVoucherInvalid.
  ///
  /// In en, this message translates to:
  /// **'The voucher code you entered is not valid.'**
  String get errorVoucherInvalid;

  /// No description provided for @errorPlanLimitReached.
  ///
  /// In en, this message translates to:
  /// **'You have reached your plans limit. Please upgrade your plan.'**
  String get errorPlanLimitReached;

  /// No description provided for @errorPlanNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'This feature is not available in your current plan.'**
  String get errorPlanNotAllowed;

  /// No description provided for @errorPlanUpgradeNotYearly.
  ///
  /// In en, this message translates to:
  /// **'The plan upgrade must be paid for annually, as the current plan is also billed annually.'**
  String get errorPlanUpgradeNotYearly;

  /// No description provided for @partOfPaidPlanFrom.
  ///
  /// In en, this message translates to:
  /// **'Part of the paid plan of'**
  String get partOfPaidPlanFrom;

  /// No description provided for @subscriptionCurrentPlanBadge.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get subscriptionCurrentPlanBadge;

  /// No description provided for @year.
  ///
  /// In en, this message translates to:
  /// **'year'**
  String get year;

  /// No description provided for @yearly.
  ///
  /// In en, this message translates to:
  /// **'Yearly'**
  String get yearly;

  /// No description provided for @month.
  ///
  /// In en, this message translates to:
  /// **'month'**
  String get month;

  /// No description provided for @monthly.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get monthly;

  /// No description provided for @manageAdditionalUsers.
  ///
  /// In en, this message translates to:
  /// **'Manage additional users'**
  String get manageAdditionalUsers;

  /// No description provided for @open.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// No description provided for @buy.
  ///
  /// In en, this message translates to:
  /// **'Buy'**
  String get buy;

  /// No description provided for @autoRenewal.
  ///
  /// In en, this message translates to:
  /// **'Auto renewal'**
  String get autoRenewal;

  /// No description provided for @additionalUsersList.
  ///
  /// In en, this message translates to:
  /// **'Your additional users'**
  String get additionalUsersList;

  /// No description provided for @galleryExportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Successfully saved in the Gallery.'**
  String get galleryExportSuccess;

  /// No description provided for @galleryCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get galleryCancel;

  /// No description provided for @memoriesEmpty.
  ///
  /// In en, this message translates to:
  /// **'As soon as you save pictures or videos, they end up here in your memories.'**
  String get memoriesEmpty;

  /// No description provided for @deleteOkBtnForAll.
  ///
  /// In en, this message translates to:
  /// **'Delete for all'**
  String get deleteOkBtnForAll;

  /// No description provided for @memoriesRemovedLocallySnackbar.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Removed from this device, still backed up in the cloud} other {Removed {count} items from this device, still backed up in the cloud}}'**
  String memoriesRemovedLocallySnackbar(num count);

  /// No description provided for @memoriesDeleteSnackbarSuccess.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {Deleted 1 item successfully} other {Deleted {count} items successfully}}'**
  String memoriesDeleteSnackbarSuccess(num count);

  /// No description provided for @deleteOkBtnForMe.
  ///
  /// In en, this message translates to:
  /// **'Delete for me'**
  String get deleteOkBtnForMe;

  /// No description provided for @deleteOnlyForMe.
  ///
  /// In en, this message translates to:
  /// **'Delete only for me'**
  String get deleteOnlyForMe;

  /// No description provided for @messageDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'The message could not be deleted. Please try again.'**
  String get messageDeleteFailed;

  /// No description provided for @deleteImageTitle.
  ///
  /// In en, this message translates to:
  /// **'Are you sure?'**
  String get deleteImageTitle;

  /// No description provided for @deleteMemoriesBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {The image will be irrevocably deleted.} other {The {count} images will be irrevocably deleted.}}'**
  String deleteMemoriesBody(num count);

  /// No description provided for @deleteMemoriesLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Local Only'**
  String get deleteMemoriesLocalOnly;

  /// No description provided for @deleteMemoriesCompletely.
  ///
  /// In en, this message translates to:
  /// **'Completely'**
  String get deleteMemoriesCompletely;

  /// No description provided for @memoriesSelectedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 Element} other {{count} Elements}}'**
  String memoriesSelectedCount(num count);

  /// No description provided for @memoriesMenuSelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get memoriesMenuSelectAll;

  /// No description provided for @memoriesMenuDeselectAll.
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get memoriesMenuDeselectAll;

  /// No description provided for @memoriesMenuExport.
  ///
  /// In en, this message translates to:
  /// **'Export to gallery'**
  String get memoriesMenuExport;

  /// No description provided for @memoriesMenuFavorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get memoriesMenuFavorite;

  /// No description provided for @memoriesMenuDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete completely'**
  String get memoriesMenuDelete;

  /// No description provided for @memoriesMenuDeleteLocal.
  ///
  /// In en, this message translates to:
  /// **'Delete locally'**
  String get memoriesMenuDeleteLocal;

  /// No description provided for @settingsBackup.
  ///
  /// In en, this message translates to:
  /// **'Backup'**
  String get settingsBackup;

  /// No description provided for @backupNoPasswordRecovery.
  ///
  /// In en, this message translates to:
  /// **'Due to twonly\'s security system, there is (currently) no password recovery function. Therefore, you must remember your password or, better yet, write it down.'**
  String get backupNoPasswordRecovery;

  /// No description provided for @backupInsecurePassword.
  ///
  /// In en, this message translates to:
  /// **'Insecure password'**
  String get backupInsecurePassword;

  /// No description provided for @backupInsecurePasswordDesc.
  ///
  /// In en, this message translates to:
  /// **'The chosen password is very insecure and can therefore easily be guessed by attackers. Please choose a secure password.'**
  String get backupInsecurePasswordDesc;

  /// No description provided for @backupInsecurePasswordOk.
  ///
  /// In en, this message translates to:
  /// **'Continue anyway'**
  String get backupInsecurePasswordOk;

  /// No description provided for @backupInsecurePasswordCancel.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get backupInsecurePasswordCancel;

  /// No description provided for @backupTwonlySafeLongDesc.
  ///
  /// In en, this message translates to:
  /// **'twonly does not have any central user accounts. A key pair is created during installation, which consists of a public and a private key. The private key is only stored on your device to protect it from unauthorized access. The public key is uploaded to the server and linked to your chosen username so that others can find you.\n\ntwonly Backup regularly creates an encrypted, anonymous backup of your private key together with your contacts and settings. Your username and chosen password are enough to restore this data on another device.'**
  String get backupTwonlySafeLongDesc;

  /// No description provided for @backupSelectStrongPassword.
  ///
  /// In en, this message translates to:
  /// **'Select a secure password. It is recommended to generate and store it via your password manager of choice.'**
  String get backupSelectStrongPassword;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordRepeated.
  ///
  /// In en, this message translates to:
  /// **'Repeat password'**
  String get passwordRepeated;

  /// No description provided for @passwordRepeatedNotEqual.
  ///
  /// In en, this message translates to:
  /// **'Passwords do not match.'**
  String get passwordRepeatedNotEqual;

  /// No description provided for @backupPasswordRequirement.
  ///
  /// In en, this message translates to:
  /// **'Password must be at least 10 characters long.'**
  String get backupPasswordRequirement;

  /// No description provided for @backupPasswordBreachCheck.
  ///
  /// In en, this message translates to:
  /// **'Check for known data breaches'**
  String get backupPasswordBreachCheck;

  /// No description provided for @backupPasswordBreachCheckInfo.
  ///
  /// In en, this message translates to:
  /// **'About the data breach check'**
  String get backupPasswordBreachCheckInfo;

  /// No description provided for @backupPasswordBreachCheckDesc.
  ///
  /// In en, this message translates to:
  /// **'twonly checks whether your password appears in known data breaches. Attackers try leaked passwords first.\n\nThe check uses the service Have I Been Pwned. Your password never leaves your device: only the first 5 characters of its SHA-1 hash are sent, and the comparison happens on your device. The service also sees your IP address.\n\nThe check is optional. Uncheck the box if you do not want to use it.'**
  String get backupPasswordBreachCheckDesc;

  /// No description provided for @backupPasswordBreached.
  ///
  /// In en, this message translates to:
  /// **'Password found in a data breach'**
  String get backupPasswordBreached;

  /// No description provided for @backupPasswordBreachedDesc.
  ///
  /// In en, this message translates to:
  /// **'This password appears in a known data breach and is therefore easy for attackers to guess. Please choose a different password.'**
  String get backupPasswordBreachedDesc;

  /// No description provided for @backupPasswordBreachCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Data breach check failed'**
  String get backupPasswordBreachCheckFailed;

  /// No description provided for @backupPasswordBreachCheckFailedDesc.
  ///
  /// In en, this message translates to:
  /// **'Your password could not be checked for known data breaches. Check your internet connection and try again, or continue without the check.'**
  String get backupPasswordBreachCheckFailedDesc;

  /// No description provided for @backupEnableBackup.
  ///
  /// In en, this message translates to:
  /// **'Enable Password Backup'**
  String get backupEnableBackup;

  /// No description provided for @backupProgressPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing backup…'**
  String get backupProgressPreparing;

  /// No description provided for @backupProgressSnapshotting.
  ///
  /// In en, this message translates to:
  /// **'Copying databases…'**
  String get backupProgressSnapshotting;

  /// No description provided for @backupProgressExporting.
  ///
  /// In en, this message translates to:
  /// **'Preparing backup data…'**
  String get backupProgressExporting;

  /// No description provided for @backupProgressCompressing.
  ///
  /// In en, this message translates to:
  /// **'Compressing backup…'**
  String get backupProgressCompressing;

  /// No description provided for @backupProgressEncrypting.
  ///
  /// In en, this message translates to:
  /// **'Encrypting backup…'**
  String get backupProgressEncrypting;

  /// No description provided for @backupProgressUploadingIdentity.
  ///
  /// In en, this message translates to:
  /// **'Uploading account recovery…'**
  String get backupProgressUploadingIdentity;

  /// No description provided for @backupProgressUploadingArchive.
  ///
  /// In en, this message translates to:
  /// **'Uploading encrypted backup…'**
  String get backupProgressUploadingArchive;

  /// No description provided for @backupTwonlySaveNow.
  ///
  /// In en, this message translates to:
  /// **'Save now'**
  String get backupTwonlySaveNow;

  /// No description provided for @backupChangePassword.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get backupChangePassword;

  /// No description provided for @backupChangePasswordAuthReason.
  ///
  /// In en, this message translates to:
  /// **'Changing backup password'**
  String get backupChangePasswordAuthReason;

  /// No description provided for @backupChangePasswordAuthFailed.
  ///
  /// In en, this message translates to:
  /// **'You can only change your password after you have authenticated!'**
  String get backupChangePasswordAuthFailed;

  /// No description provided for @backupChangePasswordFailed.
  ///
  /// In en, this message translates to:
  /// **'Your password could not be changed. Your previous password still works. Check your internet connection and try again.'**
  String get backupChangePasswordFailed;

  /// No description provided for @backupFreeSpaceWithCloud.
  ///
  /// In en, this message translates to:
  /// **'Free Space with Cloud Backup'**
  String get backupFreeSpaceWithCloud;

  /// No description provided for @backupMemoriesNotEnabled.
  ///
  /// In en, this message translates to:
  /// **'Not enabled'**
  String get backupMemoriesNotEnabled;

  /// No description provided for @backupMemoriesUpgradeRequired.
  ///
  /// In en, this message translates to:
  /// **'Upgrade required'**
  String get backupMemoriesUpgradeRequired;

  /// No description provided for @todayAt.
  ///
  /// In en, this message translates to:
  /// **'Today at {time}'**
  String todayAt(Object time);

  /// No description provided for @yesterdayAt.
  ///
  /// In en, this message translates to:
  /// **'Yesterday at {time}'**
  String yesterdayAt(Object time);

  /// No description provided for @twonlySafeRecoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Restore backup'**
  String get twonlySafeRecoverTitle;

  /// No description provided for @twonlySafeRecoverBtn.
  ///
  /// In en, this message translates to:
  /// **'Restore backup'**
  String get twonlySafeRecoverBtn;

  /// No description provided for @twonlySafeRecoverDesc.
  ///
  /// In en, this message translates to:
  /// **'Enter your username and the password of your backup.'**
  String get twonlySafeRecoverDesc;

  /// No description provided for @twonlySafeRecoverOr.
  ///
  /// In en, this message translates to:
  /// **'or'**
  String get twonlySafeRecoverOr;

  /// No description provided for @inviteFriends.
  ///
  /// In en, this message translates to:
  /// **'Invite your friends'**
  String get inviteFriends;

  /// No description provided for @inviteFriendsShareBtn.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get inviteFriendsShareBtn;

  /// No description provided for @inviteFriendsShareText.
  ///
  /// In en, this message translates to:
  /// **'Let\'s switch to twonly: {url}'**
  String inviteFriendsShareText(Object url);

  /// No description provided for @appOutdated.
  ///
  /// In en, this message translates to:
  /// **'Your version of twonly is out of date.'**
  String get appOutdated;

  /// No description provided for @appOutdatedBtn.
  ///
  /// In en, this message translates to:
  /// **'Update Now'**
  String get appOutdatedBtn;

  /// No description provided for @doubleClickToReopen.
  ///
  /// In en, this message translates to:
  /// **'Double-click\nto open again'**
  String get doubleClickToReopen;

  /// No description provided for @uploadLimitReached.
  ///
  /// In en, this message translates to:
  /// **'The upload limit has\nbeen reached. Upgrade to Pro\nor wait until tomorrow.'**
  String get uploadLimitReached;

  /// No description provided for @uploadStorageFull.
  ///
  /// In en, this message translates to:
  /// **'Upload storage full.\nFrees up once friends\nreceive your media.'**
  String get uploadStorageFull;

  /// No description provided for @fileLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Maximum file size\nexceeded'**
  String get fileLimitReached;

  /// No description provided for @retransmissionRequested.
  ///
  /// In en, this message translates to:
  /// **'Retransmission requested'**
  String get retransmissionRequested;

  /// No description provided for @reportUserTitle.
  ///
  /// In en, this message translates to:
  /// **'Report {username}'**
  String reportUserTitle(Object username);

  /// No description provided for @reportUserReason.
  ///
  /// In en, this message translates to:
  /// **'Reporting reason'**
  String get reportUserReason;

  /// No description provided for @reportUser.
  ///
  /// In en, this message translates to:
  /// **'Report contact'**
  String get reportUser;

  /// No description provided for @reportUserConfirm.
  ///
  /// In en, this message translates to:
  /// **'Report'**
  String get reportUserConfirm;

  /// No description provided for @newDeviceRegistered.
  ///
  /// In en, this message translates to:
  /// **'You have logged in on another device. You have therefore been logged out here.'**
  String get newDeviceRegistered;

  /// No description provided for @tabToRemoveEmoji.
  ///
  /// In en, this message translates to:
  /// **'Tab to remove'**
  String get tabToRemoveEmoji;

  /// No description provided for @quotedMessageWasDeleted.
  ///
  /// In en, this message translates to:
  /// **'The quoted message has been deleted.'**
  String get quotedMessageWasDeleted;

  /// No description provided for @messageWasDeleted.
  ///
  /// In en, this message translates to:
  /// **'Message has been deleted.'**
  String get messageWasDeleted;

  /// No description provided for @messageWasDeletedShort.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get messageWasDeletedShort;

  /// No description provided for @sent.
  ///
  /// In en, this message translates to:
  /// **'Delivered'**
  String get sent;

  /// No description provided for @sentTo.
  ///
  /// In en, this message translates to:
  /// **'Delivered to'**
  String get sentTo;

  /// No description provided for @received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get received;

  /// No description provided for @opened.
  ///
  /// In en, this message translates to:
  /// **'Opened'**
  String get opened;

  /// No description provided for @waitingForInternet.
  ///
  /// In en, this message translates to:
  /// **'Waiting for internet'**
  String get waitingForInternet;

  /// No description provided for @editHistory.
  ///
  /// In en, this message translates to:
  /// **'Edit history'**
  String get editHistory;

  /// No description provided for @fileSize.
  ///
  /// In en, this message translates to:
  /// **'File size'**
  String get fileSize;

  /// No description provided for @archivedChats.
  ///
  /// In en, this message translates to:
  /// **'Archived chats'**
  String get archivedChats;

  /// No description provided for @durationShortSecond.
  ///
  /// In en, this message translates to:
  /// **'Sec.'**
  String get durationShortSecond;

  /// No description provided for @durationShortMinute.
  ///
  /// In en, this message translates to:
  /// **'Min.'**
  String get durationShortMinute;

  /// No description provided for @durationShortHour.
  ///
  /// In en, this message translates to:
  /// **'Hrs.'**
  String get durationShortHour;

  /// No description provided for @durationShortDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 Day} other{{count} Days}}'**
  String durationShortDays(num count);

  /// No description provided for @durationAfterDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String durationAfterDays(num count);

  /// No description provided for @contacts.
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get contacts;

  /// No description provided for @groups.
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get groups;

  /// No description provided for @newGroup.
  ///
  /// In en, this message translates to:
  /// **'New group'**
  String get newGroup;

  /// No description provided for @selectMembers.
  ///
  /// In en, this message translates to:
  /// **'Select members'**
  String get selectMembers;

  /// No description provided for @selectAllContacts.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get selectAllContacts;

  /// No description provided for @deselectAllContacts.
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get deselectAllContacts;

  /// No description provided for @selectGroupName.
  ///
  /// In en, this message translates to:
  /// **'Select group name'**
  String get selectGroupName;

  /// No description provided for @groupNameInput.
  ///
  /// In en, this message translates to:
  /// **'Group name'**
  String get groupNameInput;

  /// No description provided for @contactGroupNamePlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Enter name here'**
  String get contactGroupNamePlaceholder;

  /// No description provided for @groupMembers.
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get groupMembers;

  /// No description provided for @addMember.
  ///
  /// In en, this message translates to:
  /// **'Add member'**
  String get addMember;

  /// No description provided for @createGroup.
  ///
  /// In en, this message translates to:
  /// **'Create group'**
  String get createGroup;

  /// No description provided for @leaveGroup.
  ///
  /// In en, this message translates to:
  /// **'Leave group'**
  String get leaveGroup;

  /// No description provided for @createContactRequest.
  ///
  /// In en, this message translates to:
  /// **'Create contact request'**
  String get createContactRequest;

  /// No description provided for @contactRequestSend.
  ///
  /// In en, this message translates to:
  /// **'Contact request send'**
  String get contactRequestSend;

  /// No description provided for @makeAdmin.
  ///
  /// In en, this message translates to:
  /// **'Make admin'**
  String get makeAdmin;

  /// No description provided for @removeAdmin.
  ///
  /// In en, this message translates to:
  /// **'Remove as admin'**
  String get removeAdmin;

  /// No description provided for @removeFromGroup.
  ///
  /// In en, this message translates to:
  /// **'Remove from group'**
  String get removeFromGroup;

  /// No description provided for @admin.
  ///
  /// In en, this message translates to:
  /// **'Admin'**
  String get admin;

  /// No description provided for @revokeAdminRightsTitle.
  ///
  /// In en, this message translates to:
  /// **'Revoke {username}\'s admin rights?'**
  String revokeAdminRightsTitle(Object username);

  /// No description provided for @revokeAdminRightsOkBtn.
  ///
  /// In en, this message translates to:
  /// **'Remove as admin'**
  String get revokeAdminRightsOkBtn;

  /// No description provided for @makeAdminRightsTitle.
  ///
  /// In en, this message translates to:
  /// **'Make {username} an admin?'**
  String makeAdminRightsTitle(Object username);

  /// No description provided for @makeAdminRightsBody.
  ///
  /// In en, this message translates to:
  /// **'{username} will be able to edit this group and its members.'**
  String makeAdminRightsBody(Object username);

  /// No description provided for @makeAdminRightsOkBtn.
  ///
  /// In en, this message translates to:
  /// **'Make admin'**
  String get makeAdminRightsOkBtn;

  /// No description provided for @updateGroup.
  ///
  /// In en, this message translates to:
  /// **'Update group'**
  String get updateGroup;

  /// No description provided for @alreadyInGroup.
  ///
  /// In en, this message translates to:
  /// **'Already in Group'**
  String get alreadyInGroup;

  /// No description provided for @contactNotVerified.
  ///
  /// In en, this message translates to:
  /// **'Not verified'**
  String get contactNotVerified;

  /// No description provided for @removeContactFromGroupTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {username} from this group?'**
  String removeContactFromGroupTitle(Object username);

  /// No description provided for @youChangedGroupName.
  ///
  /// In en, this message translates to:
  /// **'You have changed the group name to \"{newGroupName}\".'**
  String youChangedGroupName(Object newGroupName);

  /// No description provided for @makerChangedGroupName.
  ///
  /// In en, this message translates to:
  /// **'{maker} has changed the group name to \"{newGroupName}\".'**
  String makerChangedGroupName(Object maker, Object newGroupName);

  /// No description provided for @youCreatedGroup.
  ///
  /// In en, this message translates to:
  /// **'You have created the group.'**
  String get youCreatedGroup;

  /// No description provided for @makerCreatedGroup.
  ///
  /// In en, this message translates to:
  /// **'{maker} has created the group.'**
  String makerCreatedGroup(Object maker);

  /// No description provided for @youRemovedMember.
  ///
  /// In en, this message translates to:
  /// **'You have removed {affected} from the group.'**
  String youRemovedMember(Object affected);

  /// No description provided for @makerRemovedMember.
  ///
  /// In en, this message translates to:
  /// **'{maker} has removed {affected} from the group.'**
  String makerRemovedMember(Object affected, Object maker);

  /// No description provided for @youAddedMember.
  ///
  /// In en, this message translates to:
  /// **'You have added {affected} to the group.'**
  String youAddedMember(Object affected);

  /// No description provided for @makerAddedMember.
  ///
  /// In en, this message translates to:
  /// **'{maker} has added {affected} to the group.'**
  String makerAddedMember(Object affected, Object maker);

  /// No description provided for @youMadeAdmin.
  ///
  /// In en, this message translates to:
  /// **'You made {affected} an admin.'**
  String youMadeAdmin(Object affected);

  /// No description provided for @makerMadeAdmin.
  ///
  /// In en, this message translates to:
  /// **'{maker} made {affected} an admin.'**
  String makerMadeAdmin(Object affected, Object maker);

  /// No description provided for @youRevokedAdminRights.
  ///
  /// In en, this message translates to:
  /// **'You revoked {affectedR}\'s admin rights.'**
  String youRevokedAdminRights(Object affectedR);

  /// No description provided for @makerRevokedAdminRights.
  ///
  /// In en, this message translates to:
  /// **'{maker} revoked {affectedR}\'s admin rights.'**
  String makerRevokedAdminRights(Object affectedR, Object maker);

  /// No description provided for @youLeftGroup.
  ///
  /// In en, this message translates to:
  /// **'You have left the group.'**
  String get youLeftGroup;

  /// No description provided for @makerLeftGroup.
  ///
  /// In en, this message translates to:
  /// **'{maker} has left the group.'**
  String makerLeftGroup(Object maker);

  /// No description provided for @groupActionUnknownAdminKey.
  ///
  /// In en, this message translates to:
  /// **'An unknown key can now change this group.'**
  String get groupActionUnknownAdminKey;

  /// No description provided for @groupActionYou.
  ///
  /// In en, this message translates to:
  /// **'you'**
  String get groupActionYou;

  /// No description provided for @groupActionYour.
  ///
  /// In en, this message translates to:
  /// **'your'**
  String get groupActionYour;

  /// No description provided for @notificationFillerIn.
  ///
  /// In en, this message translates to:
  /// **'in'**
  String get notificationFillerIn;

  /// No description provided for @notificationLiveLocation.
  ///
  /// In en, this message translates to:
  /// **'shared their live location{inGroup}.'**
  String notificationLiveLocation(Object inGroup);

  /// No description provided for @notificationFlamesRestored.
  ///
  /// In en, this message translates to:
  /// **'has restored your flames{inGroup}.'**
  String notificationFlamesRestored(Object inGroup);

  /// No description provided for @notificationMention.
  ///
  /// In en, this message translates to:
  /// **'mentioned you in a message{inGroup}.'**
  String notificationMention(Object inGroup);

  /// No description provided for @chatMentionUnknownUser.
  ///
  /// In en, this message translates to:
  /// **'Unknown user'**
  String get chatMentionUnknownUser;

  /// No description provided for @notificationText.
  ///
  /// In en, this message translates to:
  /// **'sent a message{inGroup}.'**
  String notificationText(Object inGroup);

  /// No description provided for @notificationTextMessages.
  ///
  /// In en, this message translates to:
  /// **'sent {count} messages{inGroup}.'**
  String notificationTextMessages(Object count, Object inGroup);

  /// No description provided for @notificationTwonly.
  ///
  /// In en, this message translates to:
  /// **'sent a twonly{inGroup}.'**
  String notificationTwonly(Object inGroup);

  /// No description provided for @notificationVideo.
  ///
  /// In en, this message translates to:
  /// **'sent a video{inGroup}.'**
  String notificationVideo(Object inGroup);

  /// No description provided for @notificationImage.
  ///
  /// In en, this message translates to:
  /// **'sent an image{inGroup}.'**
  String notificationImage(Object inGroup);

  /// No description provided for @notificationAudio.
  ///
  /// In en, this message translates to:
  /// **'sent a voice message{inGroup}.'**
  String notificationAudio(Object inGroup);

  /// No description provided for @notificationAddedToGroup.
  ///
  /// In en, this message translates to:
  /// **'has added you to \"{groupname}\"'**
  String notificationAddedToGroup(Object groupname);

  /// No description provided for @notificationContactRequest.
  ///
  /// In en, this message translates to:
  /// **'wants to connect with you.'**
  String get notificationContactRequest;

  /// No description provided for @notificationAcceptRequest.
  ///
  /// In en, this message translates to:
  /// **'is now connected with you.'**
  String get notificationAcceptRequest;

  /// No description provided for @notificationStoredMediaFile.
  ///
  /// In en, this message translates to:
  /// **'has stored your image.'**
  String get notificationStoredMediaFile;

  /// No description provided for @notificationReaction.
  ///
  /// In en, this message translates to:
  /// **'has reacted to your image.'**
  String get notificationReaction;

  /// No description provided for @notificationReopenedMedia.
  ///
  /// In en, this message translates to:
  /// **'has reopened your image.'**
  String get notificationReopenedMedia;

  /// No description provided for @notificationReactionToVideo.
  ///
  /// In en, this message translates to:
  /// **'has reacted with {reaction} to your video.'**
  String notificationReactionToVideo(Object reaction);

  /// No description provided for @notificationReactionToText.
  ///
  /// In en, this message translates to:
  /// **'has reacted with {reaction} to your message.'**
  String notificationReactionToText(Object reaction);

  /// No description provided for @notificationReactionToImage.
  ///
  /// In en, this message translates to:
  /// **'has reacted with {reaction} to your image.'**
  String notificationReactionToImage(Object reaction);

  /// No description provided for @notificationReactionToAudio.
  ///
  /// In en, this message translates to:
  /// **'has reacted with {reaction} to your audio message.'**
  String notificationReactionToAudio(Object reaction);

  /// No description provided for @notificationResponse.
  ///
  /// In en, this message translates to:
  /// **'has responded{inGroup}.'**
  String notificationResponse(Object inGroup);

  /// No description provided for @notificationResponseTo.
  ///
  /// In en, this message translates to:
  /// **'has responded to {name}{inGroup}.'**
  String notificationResponseTo(Object inGroup, Object name);

  /// No description provided for @notificationCategoryMessageTitle.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get notificationCategoryMessageTitle;

  /// No description provided for @notificationConnectionFallback.
  ///
  /// In en, this message translates to:
  /// **'You may have new messages.'**
  String get notificationConnectionFallback;

  /// No description provided for @groupContextMenuDeleteGroup.
  ///
  /// In en, this message translates to:
  /// **'This will permanently delete all messages in this chat.'**
  String get groupContextMenuDeleteGroup;

  /// No description provided for @deleteChatHistoryTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete message history?'**
  String get deleteChatHistoryTitle;

  /// No description provided for @groupYouAreNowLongerAMember.
  ///
  /// In en, this message translates to:
  /// **'You are no longer part of this group.'**
  String get groupYouAreNowLongerAMember;

  /// No description provided for @groupNetworkIssue.
  ///
  /// In en, this message translates to:
  /// **'Network issue. Try again later.'**
  String get groupNetworkIssue;

  /// No description provided for @groupUnknownAdminKeyTitle.
  ///
  /// In en, this message translates to:
  /// **'Unknown admin access'**
  String get groupUnknownAdminKeyTitle;

  /// No description provided for @groupUnknownAdminKeySubtitle.
  ///
  /// In en, this message translates to:
  /// **'A key that belongs to none of the admins can change this group.'**
  String get groupUnknownAdminKeySubtitle;

  /// No description provided for @groupUnknownAdminKeyBody.
  ///
  /// In en, this message translates to:
  /// **'A key that belongs to none of the visible admins can change this group. It can be an admin\'s old phone, or somebody gave themselves hidden access.'**
  String get groupUnknownAdminKeyBody;

  /// No description provided for @groupUnknownAdminKeyRemoveQuestion.
  ///
  /// In en, this message translates to:
  /// **'Removing it takes nothing from the visible admins. Remove the access?'**
  String get groupUnknownAdminKeyRemoveQuestion;

  /// No description provided for @groupUnknownAdminKeyRemoveBtn.
  ///
  /// In en, this message translates to:
  /// **'Remove access'**
  String get groupUnknownAdminKeyRemoveBtn;

  /// No description provided for @groupUnknownAdminKeyAskAdmin.
  ///
  /// In en, this message translates to:
  /// **'An admin can remove this access.'**
  String get groupUnknownAdminKeyAskAdmin;

  /// No description provided for @groupUnknownAdminKeyKeyMissing.
  ///
  /// In en, this message translates to:
  /// **'The key of one of the admins is still missing, so the unknown key could be theirs. Try again once they have been online.'**
  String get groupUnknownAdminKeyKeyMissing;

  /// No description provided for @leaveGroupSelectOtherAdminTitle.
  ///
  /// In en, this message translates to:
  /// **'Select another admin'**
  String get leaveGroupSelectOtherAdminTitle;

  /// No description provided for @leaveGroupSelectOtherAdminBody.
  ///
  /// In en, this message translates to:
  /// **'To leave the group, you must first select a new administrator.'**
  String get leaveGroupSelectOtherAdminBody;

  /// No description provided for @leaveGroupSureTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave group'**
  String get leaveGroupSureTitle;

  /// No description provided for @leaveGroupSureBody.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to leave the group?'**
  String get leaveGroupSureBody;

  /// No description provided for @leaveGroupSureOkBtn.
  ///
  /// In en, this message translates to:
  /// **'Leave group'**
  String get leaveGroupSureOkBtn;

  /// No description provided for @changeDisplayMaxTime.
  ///
  /// In en, this message translates to:
  /// **'Chats will now be deleted after {time} ({username}).'**
  String changeDisplayMaxTime(Object time, Object username);

  /// No description provided for @youChangedDisplayMaxTime.
  ///
  /// In en, this message translates to:
  /// **'Chats will now be deleted after {time}.'**
  String youChangedDisplayMaxTime(Object time);

  /// No description provided for @changeDisplayMaxTimeNever.
  ///
  /// In en, this message translates to:
  /// **'Chats will no longer be deleted automatically ({username}).'**
  String changeDisplayMaxTimeNever(Object username);

  /// No description provided for @youChangedDisplayMaxTimeNever.
  ///
  /// In en, this message translates to:
  /// **'Chats will no longer be deleted automatically.'**
  String get youChangedDisplayMaxTimeNever;

  /// No description provided for @userGotReported.
  ///
  /// In en, this message translates to:
  /// **'User has been reported.'**
  String get userGotReported;

  /// No description provided for @chatDeletionPresetHour.
  ///
  /// In en, this message translates to:
  /// **'1 hour'**
  String get chatDeletionPresetHour;

  /// No description provided for @chatDeletionPresetDay.
  ///
  /// In en, this message translates to:
  /// **'1 day'**
  String get chatDeletionPresetDay;

  /// No description provided for @chatDeletionPresetWeek.
  ///
  /// In en, this message translates to:
  /// **'1 week'**
  String get chatDeletionPresetWeek;

  /// No description provided for @chatDeletionPresetMonth.
  ///
  /// In en, this message translates to:
  /// **'1 month'**
  String get chatDeletionPresetMonth;

  /// No description provided for @chatDeletionPresetYear.
  ///
  /// In en, this message translates to:
  /// **'1 year'**
  String get chatDeletionPresetYear;

  /// No description provided for @chatDeletionPresetNever.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get chatDeletionPresetNever;

  /// No description provided for @chatDeletionCustomChoice.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get chatDeletionCustomChoice;

  /// No description provided for @customChatDeletionTimer.
  ///
  /// In en, this message translates to:
  /// **'Custom timer'**
  String get customChatDeletionTimer;

  /// No description provided for @chatDeletionDuration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get chatDeletionDuration;

  /// No description provided for @chatDeletionUnitHours.
  ///
  /// In en, this message translates to:
  /// **'Hours'**
  String get chatDeletionUnitHours;

  /// No description provided for @chatDeletionUnitDays.
  ///
  /// In en, this message translates to:
  /// **'Days'**
  String get chatDeletionUnitDays;

  /// No description provided for @chatDeletionUnitWeeks.
  ///
  /// In en, this message translates to:
  /// **'Weeks'**
  String get chatDeletionUnitWeeks;

  /// No description provided for @chatDeletionUnitMonths.
  ///
  /// In en, this message translates to:
  /// **'Months'**
  String get chatDeletionUnitMonths;

  /// No description provided for @chatDeletionDurationInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid duration.'**
  String get chatDeletionDurationInvalid;

  /// No description provided for @deleteChatAfter.
  ///
  /// In en, this message translates to:
  /// **'Delete chat after...'**
  String get deleteChatAfter;

  /// No description provided for @deleteChatAfterAnHour.
  ///
  /// In en, this message translates to:
  /// **'one hour.'**
  String get deleteChatAfterAnHour;

  /// No description provided for @deleteChatAfterADay.
  ///
  /// In en, this message translates to:
  /// **'one day.'**
  String get deleteChatAfterADay;

  /// No description provided for @deleteChatAfterAWeek.
  ///
  /// In en, this message translates to:
  /// **'one week.'**
  String get deleteChatAfterAWeek;

  /// No description provided for @deleteChatAfterAMonth.
  ///
  /// In en, this message translates to:
  /// **'one month.'**
  String get deleteChatAfterAMonth;

  /// No description provided for @deleteChatAfterAYear.
  ///
  /// In en, this message translates to:
  /// **'one year.'**
  String get deleteChatAfterAYear;

  /// No description provided for @yourTwonlyScore.
  ///
  /// In en, this message translates to:
  /// **'Your twonly-Score'**
  String get yourTwonlyScore;

  /// No description provided for @registrationClosed.
  ///
  /// In en, this message translates to:
  /// **'Due to the current high volume of registrations, we have temporarily disabled registration to ensure that the service remains reliable. Please try again in a few days.'**
  String get registrationClosed;

  /// No description provided for @dialogAskDeleteMediaFilePopTitle.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete your masterpiece?'**
  String get dialogAskDeleteMediaFilePopTitle;

  /// No description provided for @dialogAskDeleteMediaFilePopDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get dialogAskDeleteMediaFilePopDelete;

  /// No description provided for @allowErrorTracking.
  ///
  /// In en, this message translates to:
  /// **'Share errors and crashes with us'**
  String get allowErrorTracking;

  /// No description provided for @allowErrorTrackingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'If twonly crashes or errors occur, these are automatically reported to our self-hosted Glitchtip instance. Personal data such as messages or images are never uploaded.'**
  String get allowErrorTrackingSubtitle;

  /// No description provided for @avatarSaveChanges.
  ///
  /// In en, this message translates to:
  /// **'Would you like to save the changes?'**
  String get avatarSaveChanges;

  /// No description provided for @avatarSaveChangesStore.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get avatarSaveChangesStore;

  /// No description provided for @avatarSaveChangesDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get avatarSaveChangesDiscard;

  /// No description provided for @contactAvatarTitle.
  ///
  /// In en, this message translates to:
  /// **'Avatar'**
  String get contactAvatarTitle;

  /// No description provided for @customAvatarSvgTab.
  ///
  /// In en, this message translates to:
  /// **'Public avatar'**
  String get customAvatarSvgTab;

  /// No description provided for @customAvatarCustomize.
  ///
  /// In en, this message translates to:
  /// **'Customize'**
  String get customAvatarCustomize;

  /// No description provided for @customAvatarSvgExplanation.
  ///
  /// In en, this message translates to:
  /// **'Everyone on twonly sees this avatar.'**
  String get customAvatarSvgExplanation;

  /// No description provided for @customAvatarCreateSvg.
  ///
  /// In en, this message translates to:
  /// **'Create avatar'**
  String get customAvatarCreateSvg;

  /// No description provided for @customAvatarPhotoTab.
  ///
  /// In en, this message translates to:
  /// **'Personal avatar'**
  String get customAvatarPhotoTab;

  /// No description provided for @customAvatarExplanation.
  ///
  /// In en, this message translates to:
  /// **'Replaces your public avatar for the selected audience.'**
  String get customAvatarExplanation;

  /// No description provided for @customAvatarCreate.
  ///
  /// In en, this message translates to:
  /// **'Choose photo'**
  String get customAvatarCreate;

  /// No description provided for @customAvatarReplace.
  ///
  /// In en, this message translates to:
  /// **'Change photo'**
  String get customAvatarReplace;

  /// No description provided for @customAvatarRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get customAvatarRemove;

  /// No description provided for @customAvatarAudience.
  ///
  /// In en, this message translates to:
  /// **'Who can see the photo avatar?'**
  String get customAvatarAudience;

  /// No description provided for @customAvatarAcceptedOnly.
  ///
  /// In en, this message translates to:
  /// **'Contacts only'**
  String get customAvatarAcceptedOnly;

  /// No description provided for @customAvatarEveryone.
  ///
  /// In en, this message translates to:
  /// **'Everyone'**
  String get customAvatarEveryone;

  /// No description provided for @customAvatarChooseSource.
  ///
  /// In en, this message translates to:
  /// **'Choose avatar photo'**
  String get customAvatarChooseSource;

  /// No description provided for @customAvatarCreateFailed.
  ///
  /// In en, this message translates to:
  /// **'The photo avatar could not be created.'**
  String get customAvatarCreateFailed;

  /// No description provided for @customAvatarSave.
  ///
  /// In en, this message translates to:
  /// **'Use as avatar'**
  String get customAvatarSave;

  /// No description provided for @inProcess.
  ///
  /// In en, this message translates to:
  /// **'In process'**
  String get inProcess;

  /// No description provided for @draftMessage.
  ///
  /// In en, this message translates to:
  /// **'Draft'**
  String get draftMessage;

  /// No description provided for @voiceMessageSlideToCancel.
  ///
  /// In en, this message translates to:
  /// **'Slide to cancel'**
  String get voiceMessageSlideToCancel;

  /// No description provided for @voiceMessageCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get voiceMessageCancel;

  /// No description provided for @shareYourProfile.
  ///
  /// In en, this message translates to:
  /// **'Share your profile'**
  String get shareYourProfile;

  /// No description provided for @shareProfileSheetDesc.
  ///
  /// In en, this message translates to:
  /// **'Invite your friends to twonly.'**
  String get shareProfileSheetDesc;

  /// No description provided for @shareProfileLink.
  ///
  /// In en, this message translates to:
  /// **'Your profile link'**
  String get shareProfileLink;

  /// No description provided for @shareProfileLinkCopied.
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get shareProfileLinkCopied;

  /// No description provided for @shareProfileQrCodeDesc.
  ///
  /// In en, this message translates to:
  /// **'Friends scan it to add you.'**
  String get shareProfileQrCodeDesc;

  /// No description provided for @shareProfileScanMe.
  ///
  /// In en, this message translates to:
  /// **'Scan to add me on twonly'**
  String get shareProfileScanMe;

  /// No description provided for @shareProfilePicture.
  ///
  /// In en, this message translates to:
  /// **'Profile picture for other apps'**
  String get shareProfilePicture;

  /// No description provided for @shareProfilePictureDesc.
  ///
  /// In en, this message translates to:
  /// **'Set it as your picture in other messengers, so everyone knows where to find you.'**
  String get shareProfilePictureDesc;

  /// No description provided for @shareProfileContactMe.
  ///
  /// In en, this message translates to:
  /// **'Contact me on twonly'**
  String get shareProfileContactMe;

  /// No description provided for @shareProfileShowUsername.
  ///
  /// In en, this message translates to:
  /// **'Show username and QR code'**
  String get shareProfileShowUsername;

  /// No description provided for @shareProfileMyScore.
  ///
  /// In en, this message translates to:
  /// **'My twonly Score'**
  String get shareProfileMyScore;

  /// No description provided for @shareProfileFailed.
  ///
  /// In en, this message translates to:
  /// **'The picture could not be created. Please try again.'**
  String get shareProfileFailed;

  /// No description provided for @scanOtherProfile.
  ///
  /// In en, this message translates to:
  /// **'Scan other profile'**
  String get scanOtherProfile;

  /// No description provided for @openYourOwnQRcode.
  ///
  /// In en, this message translates to:
  /// **'Open your own QR code'**
  String get openYourOwnQRcode;

  /// No description provided for @addContactQrSheetSubtext.
  ///
  /// In en, this message translates to:
  /// **'Let a friend scan this QR code to add you'**
  String get addContactQrSheetSubtext;

  /// No description provided for @letUserScanQrCode.
  ///
  /// In en, this message translates to:
  /// **'Let {username} scan this QR code'**
  String letUserScanQrCode(Object username);

  /// No description provided for @finishSetupCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Complete your profile'**
  String get finishSetupCardTitle;

  /// No description provided for @finishSetupCardDesc.
  ///
  /// In en, this message translates to:
  /// **'You are almost there! Finish setting up your account to get the most out of twonly.'**
  String get finishSetupCardDesc;

  /// No description provided for @finishSetupCardAction.
  ///
  /// In en, this message translates to:
  /// **'Resume Setup'**
  String get finishSetupCardAction;

  /// No description provided for @backupReminderTitle.
  ///
  /// In en, this message translates to:
  /// **'Activate your backup'**
  String get backupReminderTitle;

  /// No description provided for @backupReminderDesc.
  ///
  /// In en, this message translates to:
  /// **'Without a backup, there is no way to recover your account if you lose your phone or delete the app. Set up at least one of the options below.'**
  String get backupReminderDesc;

  /// No description provided for @passwordlessRecoveryReminderTitle.
  ///
  /// In en, this message translates to:
  /// **'Forgot your password?'**
  String get passwordlessRecoveryReminderTitle;

  /// No description provided for @passwordlessRecoveryReminderDesc.
  ///
  /// In en, this message translates to:
  /// **'If you ever forget your password, this is how you get your account back: your trusted friends can help you recover it without the password.'**
  String get passwordlessRecoveryReminderDesc;

  /// No description provided for @moreTrustedFriendsReminderTitle.
  ///
  /// In en, this message translates to:
  /// **'Select more trusted friends'**
  String get moreTrustedFriendsReminderTitle;

  /// No description provided for @moreTrustedFriendsReminderDesc.
  ///
  /// In en, this message translates to:
  /// **'Only a few of your trusted friends are currently available to help you recover your account. Select more friends so you can still get back in if some of them become inactive.'**
  String get moreTrustedFriendsReminderDesc;

  /// No description provided for @onboardingFinishLater.
  ///
  /// In en, this message translates to:
  /// **'Finish later'**
  String get onboardingFinishLater;

  /// No description provided for @onboardingProfileTitle.
  ///
  /// In en, this message translates to:
  /// **'Create\nyour avatar'**
  String get onboardingProfileTitle;

  /// No description provided for @onboardingProfileBody.
  ///
  /// In en, this message translates to:
  /// **'Your public avatar helps others recognize you on twonly.'**
  String get onboardingProfileBody;

  /// No description provided for @onboardingBackupBody.
  ///
  /// In en, this message translates to:
  /// **'So you can restore your account on a new phone.'**
  String get onboardingBackupBody;

  /// No description provided for @onboardingBackupPasswordSet.
  ///
  /// In en, this message translates to:
  /// **'Your backup password is set. You can keep it or choose a new one.'**
  String get onboardingBackupPasswordSet;

  /// No description provided for @onboardingUserDiscoveryShareFriends.
  ///
  /// In en, this message translates to:
  /// **'Share your friends'**
  String get onboardingUserDiscoveryShareFriends;

  /// No description provided for @onboardingUserDiscoveryShareFriendsDesc.
  ///
  /// In en, this message translates to:
  /// **'Share with your friends who you know and who you have verified. Friends can *only see mutual friends* from your friend list. You can change your mind at *any time* or *hide specific people*.'**
  String get onboardingUserDiscoveryShareFriendsDesc;

  /// No description provided for @onboardingUserDiscoveryContactsVerifiedBadge.
  ///
  /// In en, this message translates to:
  /// **'Contacts verified by your friends get a badge'**
  String get onboardingUserDiscoveryContactsVerifiedBadge;

  /// No description provided for @onboardingUserDiscoveryWhoIsRequesting.
  ///
  /// In en, this message translates to:
  /// **'Be informed about who is requesting'**
  String get onboardingUserDiscoveryWhoIsRequesting;

  /// No description provided for @userDiscoverySettingsManualApproval.
  ///
  /// In en, this message translates to:
  /// **'Ask every time before sharing'**
  String get userDiscoverySettingsManualApproval;

  /// No description provided for @userDiscoverySettingsManualApprovalDesc.
  ///
  /// In en, this message translates to:
  /// **'Before one of your friends is shared, you will be asked every time.'**
  String get userDiscoverySettingsManualApprovalDesc;

  /// No description provided for @onboardingUserDiscoveryLetFriendsFindYou.
  ///
  /// In en, this message translates to:
  /// **'Let your friends find you'**
  String get onboardingUserDiscoveryLetFriendsFindYou;

  /// No description provided for @onboardingUserDiscoveryBeRecommended.
  ///
  /// In en, this message translates to:
  /// **'Be recommended to others'**
  String get onboardingUserDiscoveryBeRecommended;

  /// No description provided for @onboardingUserDiscoveryWhatOthersSee.
  ///
  /// In en, this message translates to:
  /// **'What others will see'**
  String get onboardingUserDiscoveryWhatOthersSee;

  /// No description provided for @onboardingUserDiscoveryWhatYouSee.
  ///
  /// In en, this message translates to:
  /// **'If requested, that\'s what you will see'**
  String get onboardingUserDiscoveryWhatYouSee;

  /// No description provided for @onboardingAddContactsTitle.
  ///
  /// In en, this message translates to:
  /// **'Add new contacts'**
  String get onboardingAddContactsTitle;

  /// No description provided for @onboardingAddContactsAcceptDesc.
  ///
  /// In en, this message translates to:
  /// **'In twonly, every contact must first be accepted before you can communicate.'**
  String get onboardingAddContactsAcceptDesc;

  /// No description provided for @onboardingAddContactsMethodHeading.
  ///
  /// In en, this message translates to:
  /// **'Add contacts'**
  String get onboardingAddContactsMethodHeading;

  /// No description provided for @onboardingAddContactsMethodScan.
  ///
  /// In en, this message translates to:
  /// **'Scan the contact\'s QR code.'**
  String get onboardingAddContactsMethodScan;

  /// No description provided for @onboardingAddContactsMethodSearch.
  ///
  /// In en, this message translates to:
  /// **'Search for the username.'**
  String get onboardingAddContactsMethodSearch;

  /// No description provided for @onboardingAddContactsMethodShare.
  ///
  /// In en, this message translates to:
  /// **'Share a contact in chats.'**
  String get onboardingAddContactsMethodShare;

  /// No description provided for @linkFromUsername.
  ///
  /// In en, this message translates to:
  /// **'Is the link from {username}?'**
  String linkFromUsername(Object username);

  /// No description provided for @linkFromUsernameLong.
  ///
  /// In en, this message translates to:
  /// **'If you received the link from your friend, you can mark the user as verified, as the public key in the link matches the public key already stored for that user?'**
  String get linkFromUsernameLong;

  /// No description provided for @gotLinkFromFriend.
  ///
  /// In en, this message translates to:
  /// **'Yes, I got the link from my friend!'**
  String get gotLinkFromFriend;

  /// No description provided for @couldNotVerifyUsername.
  ///
  /// In en, this message translates to:
  /// **'Could not verify {username}'**
  String couldNotVerifyUsername(Object username);

  /// No description provided for @linkPubkeyDoesNotMatch.
  ///
  /// In en, this message translates to:
  /// **'The public key in the link does not match the public key stored for this contact. Try to meet your friend in person and scan the QR code directly!'**
  String get linkPubkeyDoesNotMatch;

  /// No description provided for @verificationMissingSession.
  ///
  /// In en, this message translates to:
  /// **'There is no secure session stored for this contact yet. Exchange a message first, then ask the person to share a new verification link.'**
  String get verificationMissingSession;

  /// No description provided for @verificationLinkInvalidTitle.
  ///
  /// In en, this message translates to:
  /// **'Invalid verification link'**
  String get verificationLinkInvalidTitle;

  /// No description provided for @verificationLinkInvalid.
  ///
  /// In en, this message translates to:
  /// **'The verification link is incomplete or invalid. Ask the person to share it again from their twonly profile.'**
  String get verificationLinkInvalid;

  /// No description provided for @verificationLinkErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Verification unavailable'**
  String get verificationLinkErrorTitle;

  /// No description provided for @verificationLinkError.
  ///
  /// In en, this message translates to:
  /// **'twonly could not check this verification link. Please try again.'**
  String get verificationLinkError;

  /// No description provided for @verificationOwnProfileTitle.
  ///
  /// In en, this message translates to:
  /// **'This is your profile'**
  String get verificationOwnProfileTitle;

  /// No description provided for @verificationOwnProfile.
  ///
  /// In en, this message translates to:
  /// **'You scanned your own verification code.'**
  String get verificationOwnProfile;

  /// No description provided for @startWithCameraOpen.
  ///
  /// In en, this message translates to:
  /// **'Start with camera open'**
  String get startWithCameraOpen;

  /// No description provided for @showImagePreviewWhenSending.
  ///
  /// In en, this message translates to:
  /// **'Display image preview when selecting recipients'**
  String get showImagePreviewWhenSending;

  /// No description provided for @alwaysShowStories.
  ///
  /// In en, this message translates to:
  /// **'Always show stories'**
  String get alwaysShowStories;

  /// No description provided for @verifiedPublicKey.
  ///
  /// In en, this message translates to:
  /// **'The identity of {username} has been successfully verified.'**
  String verifiedPublicKey(Object username);

  /// No description provided for @verificationConnectedBody.
  ///
  /// In en, this message translates to:
  /// **'You and {username} are now connected and verified.'**
  String verificationConnectedBody(Object username);

  /// No description provided for @verificationOpenChat.
  ///
  /// In en, this message translates to:
  /// **'Open chat'**
  String get verificationOpenChat;

  /// No description provided for @verificationScanAnother.
  ///
  /// In en, this message translates to:
  /// **'Scan another person'**
  String get verificationScanAnother;

  /// No description provided for @memoriesAYearAgo.
  ///
  /// In en, this message translates to:
  /// **'One year ago'**
  String get memoriesAYearAgo;

  /// No description provided for @memoriesXYearsAgo.
  ///
  /// In en, this message translates to:
  /// **'{years} years ago'**
  String memoriesXYearsAgo(Object years);

  /// No description provided for @memoriesAMonthAgo.
  ///
  /// In en, this message translates to:
  /// **'One month ago'**
  String get memoriesAMonthAgo;

  /// No description provided for @memoriesXMonthsAgo.
  ///
  /// In en, this message translates to:
  /// **'{months} months ago'**
  String memoriesXMonthsAgo(int months);

  /// No description provided for @memoriesFlashbackJumpTo.
  ///
  /// In en, this message translates to:
  /// **'Jump to'**
  String get memoriesFlashbackJumpTo;

  /// No description provided for @migrationOfMemories.
  ///
  /// In en, this message translates to:
  /// **'Migration of media files: {open} still to be processed.'**
  String migrationOfMemories(Object open);

  /// No description provided for @autoStoreAllSendUnlimitedMediaFiles.
  ///
  /// In en, this message translates to:
  /// **'Save all sent media'**
  String get autoStoreAllSendUnlimitedMediaFiles;

  /// No description provided for @autoStoreAllSendUnlimitedMediaFilesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'If you enable this option, all images you send will be saved as long as they were sent with an infinite countdown and not in twonly mode.'**
  String get autoStoreAllSendUnlimitedMediaFilesSubtitle;

  /// No description provided for @termsOfService.
  ///
  /// In en, this message translates to:
  /// **'Terms of service'**
  String get termsOfService;

  /// No description provided for @privacyPolicy.
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get privacyPolicy;

  /// No description provided for @additionalUserAddError.
  ///
  /// In en, this message translates to:
  /// **'{username} could not be added, please try again later.'**
  String additionalUserAddError(Object username);

  /// No description provided for @additionalUserAddErrorNotInFreePlan.
  ///
  /// In en, this message translates to:
  /// **'{username} is already on a paid plan and therefore could not be added.'**
  String additionalUserAddErrorNotInFreePlan(Object username);

  /// No description provided for @additionalUserAddButton.
  ///
  /// In en, this message translates to:
  /// **'Add additional user ({used}/{limit})'**
  String additionalUserAddButton(Object limit, Object used);

  /// No description provided for @additionalUserRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove this additional user'**
  String get additionalUserRemoveTitle;

  /// No description provided for @additionalUserRemoveDesc.
  ///
  /// In en, this message translates to:
  /// **'After removal, the additional user will automatically be downgraded to the free plan, and you can add another person.'**
  String get additionalUserRemoveDesc;

  /// No description provided for @additionalUserSelectTitle.
  ///
  /// In en, this message translates to:
  /// **'Select additional users'**
  String get additionalUserSelectTitle;

  /// No description provided for @additionalUserSelectButton.
  ///
  /// In en, this message translates to:
  /// **'Select users ({used}/{limit})'**
  String additionalUserSelectButton(Object limit, Object used);

  /// No description provided for @storeAsDefault.
  ///
  /// In en, this message translates to:
  /// **'Store as default'**
  String get storeAsDefault;

  /// No description provided for @groupSizeLimitError.
  ///
  /// In en, this message translates to:
  /// **'Currently, group size is limited to {size} people!'**
  String groupSizeLimitError(Object size);

  /// No description provided for @shareContactsMenu.
  ///
  /// In en, this message translates to:
  /// **'Contact'**
  String get shareContactsMenu;

  /// No description provided for @shareContactsTitle.
  ///
  /// In en, this message translates to:
  /// **'Select contacts'**
  String get shareContactsTitle;

  /// No description provided for @shareContactsSubmit.
  ///
  /// In en, this message translates to:
  /// **'Share now'**
  String get shareContactsSubmit;

  /// No description provided for @updateTwonlyMessage.
  ///
  /// In en, this message translates to:
  /// **'To see this message, you need to update twonly.'**
  String get updateTwonlyMessage;

  /// No description provided for @verificationBadgeTitle.
  ///
  /// In en, this message translates to:
  /// **'Verification'**
  String get verificationBadgeTitle;

  /// No description provided for @verificationBadgeGeneralDesc.
  ///
  /// In en, this message translates to:
  /// **'The badge gives you the peace of mind that you are messaging the *right person* and your *messages remain confidential*.'**
  String get verificationBadgeGeneralDesc;

  /// No description provided for @verificationBadgeGreenDesc.
  ///
  /// In en, this message translates to:
  /// **'A contact you have *personally verified* using the QR code.'**
  String get verificationBadgeGreenDesc;

  /// No description provided for @verificationBadgeYellowDesc.
  ///
  /// In en, this message translates to:
  /// **'A contact who has been verified by at least one of *your contacts*.'**
  String get verificationBadgeYellowDesc;

  /// No description provided for @verificationBadgeRedDesc.
  ///
  /// In en, this message translates to:
  /// **'A contact whose identity has *not* yet been verified.'**
  String get verificationBadgeRedDesc;

  /// No description provided for @manualVerificationOpen.
  ///
  /// In en, this message translates to:
  /// **'Safety numbers'**
  String get manualVerificationOpen;

  /// No description provided for @manualVerificationTitle.
  ///
  /// In en, this message translates to:
  /// **'Compare safety number'**
  String get manualVerificationTitle;

  /// No description provided for @manualVerificationMarkVerified.
  ///
  /// In en, this message translates to:
  /// **'Mark as verified'**
  String get manualVerificationMarkVerified;

  /// No description provided for @manualVerificationDescription.
  ///
  /// In en, this message translates to:
  /// **'Compare this safety number with {username}. If both devices show the same number, your end-to-end encryption is verified.'**
  String manualVerificationDescription(String username);

  /// No description provided for @manualVerificationMissingKeyTitle.
  ///
  /// In en, this message translates to:
  /// **'No safety number available'**
  String get manualVerificationMissingKeyTitle;

  /// No description provided for @manualVerificationMissingKeyDescription.
  ///
  /// In en, this message translates to:
  /// **'There is no Signal session with {username} yet. Exchange a message first, then try again.'**
  String manualVerificationMissingKeyDescription(String username);

  /// No description provided for @manualVerificationLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The safety number could not be loaded.'**
  String get manualVerificationLoadFailed;

  /// No description provided for @manualVerificationRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get manualVerificationRetry;

  /// No description provided for @manualVerificationSuccess.
  ///
  /// In en, this message translates to:
  /// **'You compared the safety number with {username} and confirmed their identity.'**
  String manualVerificationSuccess(String username);

  /// No description provided for @scanNow.
  ///
  /// In en, this message translates to:
  /// **'Scan now'**
  String get scanNow;

  /// No description provided for @openQrCode.
  ///
  /// In en, this message translates to:
  /// **'Open QR code'**
  String get openQrCode;

  /// No description provided for @letFriendScanQrToVerify.
  ///
  /// In en, this message translates to:
  /// **'Let a friend scan this QR code to verify you'**
  String get letFriendScanQrToVerify;

  /// No description provided for @deleteVerificationTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete verification?'**
  String get deleteVerificationTitle;

  /// No description provided for @deleteVerificationBody.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete this verification?'**
  String get deleteVerificationBody;

  /// No description provided for @secretQrTokenVerifiedSnackbar.
  ///
  /// In en, this message translates to:
  /// **'{username} has scanned your QR code and is now verified.'**
  String secretQrTokenVerifiedSnackbar(Object username);

  /// No description provided for @askForFriendPromotionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Help {username} get started'**
  String askForFriendPromotionsTitle(Object username);

  /// No description provided for @askForFriendPromotionsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Share friends you both know.'**
  String get askForFriendPromotionsSubtitle;

  /// No description provided for @askForFriendPromotionsButton.
  ///
  /// In en, this message translates to:
  /// **'Share friends'**
  String get askForFriendPromotionsButton;

  /// No description provided for @chatMenuViewProfile.
  ///
  /// In en, this message translates to:
  /// **'View profile'**
  String get chatMenuViewProfile;

  /// No description provided for @chatMenuGroupInfo.
  ///
  /// In en, this message translates to:
  /// **'Group info'**
  String get chatMenuGroupInfo;

  /// No description provided for @chatMenuClearChat.
  ///
  /// In en, this message translates to:
  /// **'Clear chat'**
  String get chatMenuClearChat;

  /// No description provided for @chatMenuSearch.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get chatMenuSearch;

  /// No description provided for @chatSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search messages'**
  String get chatSearchHint;

  /// No description provided for @chatSearchNoResults.
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get chatSearchNoResults;

  /// No description provided for @chatSearchResultCount.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String chatSearchResultCount(int current, int total);

  /// No description provided for @chatSearchPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous result'**
  String get chatSearchPrevious;

  /// No description provided for @chatSearchNext.
  ///
  /// In en, this message translates to:
  /// **'Next result'**
  String get chatSearchNext;

  /// No description provided for @chatSearchClose.
  ///
  /// In en, this message translates to:
  /// **'Close search'**
  String get chatSearchClose;

  /// No description provided for @mutualGroupsTitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 mutual group} other{{count} mutual groups}}'**
  String mutualGroupsTitle(num count);

  /// No description provided for @chatEntryFlameRestored.
  ///
  /// In en, this message translates to:
  /// **'{count} flames restored'**
  String chatEntryFlameRestored(Object count);

  /// No description provided for @requestedUserToastText.
  ///
  /// In en, this message translates to:
  /// **'{username} was successfully requested.'**
  String requestedUserToastText(Object username);

  /// No description provided for @profileYourQrCode.
  ///
  /// In en, this message translates to:
  /// **'Your QR code'**
  String get profileYourQrCode;

  /// No description provided for @settingsScreenLock.
  ///
  /// In en, this message translates to:
  /// **'Lock the app'**
  String get settingsScreenLock;

  /// No description provided for @settingsScreenLockSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use your phone’s unlock method to open twonly.'**
  String get settingsScreenLockSubtitle;

  /// No description provided for @settingsScreenLockAuthMessageEnable.
  ///
  /// In en, this message translates to:
  /// **'Use the screen lock from twonly.'**
  String get settingsScreenLockAuthMessageEnable;

  /// No description provided for @settingsScreenLockAuthMessageDisable.
  ///
  /// In en, this message translates to:
  /// **'Disable the screen lock from twonly.'**
  String get settingsScreenLockAuthMessageDisable;

  /// No description provided for @unlockTwonly.
  ///
  /// In en, this message translates to:
  /// **'Unlock twonly'**
  String get unlockTwonly;

  /// No description provided for @unlockTwonlyTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get unlockTwonlyTryAgain;

  /// No description provided for @unlockTwonlyDesc.
  ///
  /// In en, this message translates to:
  /// **'Use your phone\'s unlock settings to unlock twonly'**
  String get unlockTwonlyDesc;

  /// No description provided for @settingsTypingIndication.
  ///
  /// In en, this message translates to:
  /// **'Typing indicator'**
  String get settingsTypingIndication;

  /// No description provided for @settingsTypingIndicationSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show each other when you are typing. Turning this off also hides other people’s typing indicators.'**
  String get settingsTypingIndicationSubtitle;

  /// No description provided for @contactActionBlock.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get contactActionBlock;

  /// No description provided for @contactActionAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept'**
  String get contactActionAccept;

  /// No description provided for @userDiscoverySettingsMutualFriends.
  ///
  /// In en, this message translates to:
  /// **'Choose how many mutual friends a person must have for you to be suggested to them.'**
  String get userDiscoverySettingsMutualFriends;

  /// No description provided for @userDiscoverySettingsApply.
  ///
  /// In en, this message translates to:
  /// **'Apply changes'**
  String get userDiscoverySettingsApply;

  /// No description provided for @userDiscoveryEnabledDisableWarning.
  ///
  /// In en, this message translates to:
  /// **'If you disable the \"Mutual Friends\" feature, you will no longer see suggestions. You will also stop sharing your friends with new contacts.'**
  String get userDiscoveryEnabledDisableWarning;

  /// No description provided for @userDiscoveryEnabledChangeSettings.
  ///
  /// In en, this message translates to:
  /// **'Change settings'**
  String get userDiscoveryEnabledChangeSettings;

  /// No description provided for @userDiscoveryEnabledFaq.
  ///
  /// In en, this message translates to:
  /// **'In our FAQ we explain how the \"Mutual Friends\" feature works.'**
  String get userDiscoveryEnabledFaq;

  /// No description provided for @userDiscoveryDisabledIntro.
  ///
  /// In en, this message translates to:
  /// **'twonly does *not* collect your phone number or needs access to your contacts. Instead, twonly can *find your friends through mutual friends*.'**
  String get userDiscoveryDisabledIntro;

  /// No description provided for @userDiscoverySettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Mutual Friends'**
  String get userDiscoverySettingsTitle;

  /// No description provided for @userDiscoveryFeatureOffers.
  ///
  /// In en, this message translates to:
  /// **'Your benefits at a glance'**
  String get userDiscoveryFeatureOffers;

  /// No description provided for @userDiscoveryDisabledLearnMore.
  ///
  /// In en, this message translates to:
  /// **'Learn more'**
  String get userDiscoveryDisabledLearnMore;

  /// No description provided for @userDiscoveryEnabledDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Really disable?'**
  String get userDiscoveryEnabledDialogTitle;

  /// No description provided for @userDiscoveryEnabledFriendsShared.
  ///
  /// In en, this message translates to:
  /// **'Friends you share'**
  String get userDiscoveryEnabledFriendsShared;

  /// No description provided for @userDiscoveryEnabledFriendsSharedDesc.
  ///
  /// In en, this message translates to:
  /// **'You only share friends who have also activated this feature and who have reached the threshold you set.'**
  String get userDiscoveryEnabledFriendsSharedDesc;

  /// No description provided for @userDiscoverySettingsCurrentlyDisabled.
  ///
  /// In en, this message translates to:
  /// **'The feature \"Mutual Friends\" is currently disabled.'**
  String get userDiscoverySettingsCurrentlyDisabled;

  /// No description provided for @userDiscoveryEnabledNoFriendsShared.
  ///
  /// In en, this message translates to:
  /// **'You are not sharing anyone yet.'**
  String get userDiscoveryEnabledNoFriendsShared;

  /// No description provided for @userDiscoveryActionDisable.
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get userDiscoveryActionDisable;

  /// No description provided for @friendSuggestionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Friend suggestions'**
  String get friendSuggestionsTitle;

  /// No description provided for @andWord.
  ///
  /// In en, this message translates to:
  /// **'and'**
  String get andWord;

  /// No description provided for @friendSuggestionsFriendsWith.
  ///
  /// In en, this message translates to:
  /// **'Friends with {friends}.'**
  String friendSuggestionsFriendsWith(Object friends);

  /// No description provided for @friendSuggestionsGroupMemberIn.
  ///
  /// In en, this message translates to:
  /// **' Group member in {groups}.'**
  String friendSuggestionsGroupMemberIn(Object groups);

  /// No description provided for @friendSuggestionsRequest.
  ///
  /// In en, this message translates to:
  /// **'Request'**
  String get friendSuggestionsRequest;

  /// No description provided for @friendSuggestionsAskFriend.
  ///
  /// In en, this message translates to:
  /// **'Ask your friends'**
  String get friendSuggestionsAskFriend;

  /// No description provided for @askFriendsDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Ask about {username}'**
  String askFriendsDialogTitle(Object username);

  /// No description provided for @askFriendsDialogDescription.
  ///
  /// In en, this message translates to:
  /// **'Select the friends you want to ask about this user:'**
  String get askFriendsDialogDescription;

  /// No description provided for @askFriendsDialogConfirm.
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get askFriendsDialogConfirm;

  /// No description provided for @askFriendsDialogCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get askFriendsDialogCancel;

  /// No description provided for @chatAskAFriendReceivedDescription.
  ///
  /// In en, this message translates to:
  /// **'Your friend just got this as a suggestion and wants to know if he knows this person.'**
  String get chatAskAFriendReceivedDescription;

  /// No description provided for @chatAskAFriendAddedDescription.
  ///
  /// In en, this message translates to:
  /// **'You have added this user to your contacts.'**
  String get chatAskAFriendAddedDescription;

  /// No description provided for @chatAskAFriendHide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get chatAskAFriendHide;

  /// No description provided for @chatAskAFriendRequest.
  ///
  /// In en, this message translates to:
  /// **'Request'**
  String get chatAskAFriendRequest;

  /// No description provided for @chatAskAFriendUnknownUser.
  ///
  /// In en, this message translates to:
  /// **'User {userId}'**
  String chatAskAFriendUnknownUser(Object userId);

  /// No description provided for @userDiscoveryEnabledVersion.
  ///
  /// In en, this message translates to:
  /// **'Version: {version}'**
  String userDiscoveryEnabledVersion(Object version);

  /// No description provided for @userDiscoveryEnabledYourVersion.
  ///
  /// In en, this message translates to:
  /// **'Your version: {version}'**
  String userDiscoveryEnabledYourVersion(Object version);

  /// No description provided for @userDiscoveryEnabledStopSharing.
  ///
  /// In en, this message translates to:
  /// **'Stop sharing'**
  String get userDiscoveryEnabledStopSharing;

  /// No description provided for @userDiscoveryManualApprovalReachedThreshold.
  ///
  /// In en, this message translates to:
  /// **'Would you like to share {username} with your friends?'**
  String userDiscoveryManualApprovalReachedThreshold(Object username);

  /// No description provided for @userDiscoveryManualApprovalHideContact.
  ///
  /// In en, this message translates to:
  /// **'Hide contact'**
  String get userDiscoveryManualApprovalHideContact;

  /// No description provided for @userDiscoveryManualApprovalShareContact.
  ///
  /// In en, this message translates to:
  /// **'Share contact'**
  String get userDiscoveryManualApprovalShareContact;

  /// No description provided for @onboardingSetupCompleteTitle.
  ///
  /// In en, this message translates to:
  /// **'You\'re all set, {username}!'**
  String onboardingSetupCompleteTitle(Object username);

  /// No description provided for @onboardingSetupCompleteDesc.
  ///
  /// In en, this message translates to:
  /// **'You can now share your moments with your friends securely without distractions like ads.'**
  String get onboardingSetupCompleteDesc;

  /// No description provided for @exampleUserName1.
  ///
  /// In en, this message translates to:
  /// **'james'**
  String get exampleUserName1;

  /// No description provided for @exampleUserName2.
  ///
  /// In en, this message translates to:
  /// **'mary'**
  String get exampleUserName2;

  /// No description provided for @exampleUserName3.
  ///
  /// In en, this message translates to:
  /// **'john'**
  String get exampleUserName3;

  /// No description provided for @exampleUserName4.
  ///
  /// In en, this message translates to:
  /// **'patricia'**
  String get exampleUserName4;

  /// No description provided for @exampleUserName5.
  ///
  /// In en, this message translates to:
  /// **'robert'**
  String get exampleUserName5;

  /// No description provided for @exampleUserName6.
  ///
  /// In en, this message translates to:
  /// **'jennifer'**
  String get exampleUserName6;

  /// No description provided for @exampleUserName7.
  ///
  /// In en, this message translates to:
  /// **'michael'**
  String get exampleUserName7;

  /// No description provided for @exampleUserName8.
  ///
  /// In en, this message translates to:
  /// **'linda'**
  String get exampleUserName8;

  /// No description provided for @exampleUserName9.
  ///
  /// In en, this message translates to:
  /// **'william'**
  String get exampleUserName9;

  /// No description provided for @exampleUserName10.
  ///
  /// In en, this message translates to:
  /// **'lena'**
  String get exampleUserName10;

  /// No description provided for @exampleUserName11.
  ///
  /// In en, this message translates to:
  /// **'david'**
  String get exampleUserName11;

  /// No description provided for @exampleJane.
  ///
  /// In en, this message translates to:
  /// **'jane'**
  String get exampleJane;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @makerChangedUsername.
  ///
  /// In en, this message translates to:
  /// **'{maker} changed their username from {oldName} to {newName}.'**
  String makerChangedUsername(Object maker, Object oldName, Object newName);

  /// No description provided for @makerChangedDisplayName.
  ///
  /// In en, this message translates to:
  /// **'{maker} changed their display name from {oldName} to {newName}.'**
  String makerChangedDisplayName(Object maker, Object oldName, Object newName);

  /// No description provided for @recoverErrorNoInternet.
  ///
  /// In en, this message translates to:
  /// **'No internet connection. Please check your network and try again.'**
  String get recoverErrorNoInternet;

  /// No description provided for @recoverErrorUsernameNotValid.
  ///
  /// In en, this message translates to:
  /// **'There is no account with this username. Check the spelling. The account may also have been deleted.'**
  String get recoverErrorUsernameNotValid;

  /// No description provided for @recoverErrorAccountDeleted.
  ///
  /// In en, this message translates to:
  /// **'This account no longer exists on the server, so its backup can\'t be restored. Please register a new account.'**
  String get recoverErrorAccountDeleted;

  /// No description provided for @recoverErrorPasswordInvalid.
  ///
  /// In en, this message translates to:
  /// **'The password provided is incorrect.'**
  String get recoverErrorPasswordInvalid;

  /// No description provided for @recoverErrorTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The server is currently unavailable. Please try again later.'**
  String get recoverErrorTryAgainLater;

  /// No description provided for @recoverErrorUnknown.
  ///
  /// In en, this message translates to:
  /// **'An unknown error occurred. Please try again.'**
  String get recoverErrorUnknown;

  /// No description provided for @recoverErrorAppUpdateRequired.
  ///
  /// In en, this message translates to:
  /// **'The backup was made with a newer version of twonly. Please update the app and try again.'**
  String get recoverErrorAppUpdateRequired;

  /// No description provided for @recoverSuccessTitle.
  ///
  /// In en, this message translates to:
  /// **'Backup successfully recovered.'**
  String get recoverSuccessTitle;

  /// No description provided for @recoverSuccessBody.
  ///
  /// In en, this message translates to:
  /// **'Click here to open the app again'**
  String get recoverSuccessBody;

  /// No description provided for @recoverProgressTitle.
  ///
  /// In en, this message translates to:
  /// **'Restoring your backup'**
  String get recoverProgressTitle;

  /// No description provided for @recoverProgressSubtitle.
  ///
  /// In en, this message translates to:
  /// **'This might take a moment, please keep the app open.'**
  String get recoverProgressSubtitle;

  /// No description provided for @recoverProgressResolvingAccount.
  ///
  /// In en, this message translates to:
  /// **'Verifying account'**
  String get recoverProgressResolvingAccount;

  /// No description provided for @recoverProgressRestoringIdentity.
  ///
  /// In en, this message translates to:
  /// **'Restoring your identity'**
  String get recoverProgressRestoringIdentity;

  /// No description provided for @recoverProgressDownloadingArchive.
  ///
  /// In en, this message translates to:
  /// **'Downloading and decrypting messages and contacts'**
  String get recoverProgressDownloadingArchive;

  /// No description provided for @recoverProgressExtractingData.
  ///
  /// In en, this message translates to:
  /// **'Extracting data'**
  String get recoverProgressExtractingData;

  /// No description provided for @recoverProgressFinishing.
  ///
  /// In en, this message translates to:
  /// **'Finishing up'**
  String get recoverProgressFinishing;

  /// No description provided for @iosRecoveryWelcomeBack.
  ///
  /// In en, this message translates to:
  /// **'Welcome Back'**
  String get iosRecoveryWelcomeBack;

  /// No description provided for @iosRecoveryPrompt.
  ///
  /// In en, this message translates to:
  /// **'We detected a previously secured twonly identity on this device. Would you like to automatically download and restore your contacts, messages, and settings from your cloud archive?'**
  String get iosRecoveryPrompt;

  /// No description provided for @iosRecoveryNoBackupFound.
  ///
  /// In en, this message translates to:
  /// **'No backup archive could be retrieved from the server for this device.\n\nError: {error}\n\nPlease proceed to register a new twonly account.'**
  String iosRecoveryNoBackupFound(Object error);

  /// No description provided for @registerNewAccount.
  ///
  /// In en, this message translates to:
  /// **'Register New Account'**
  String get registerNewAccount;

  /// No description provided for @tryRestoreAgain.
  ///
  /// In en, this message translates to:
  /// **'Try Restore Again'**
  String get tryRestoreAgain;

  /// No description provided for @registeringNewAccount.
  ///
  /// In en, this message translates to:
  /// **'Registering new account'**
  String get registeringNewAccount;

  /// No description provided for @reregistrationRequiredTitle.
  ///
  /// In en, this message translates to:
  /// **'Please register again'**
  String get reregistrationRequiredTitle;

  /// No description provided for @reregistrationRequiredBody.
  ///
  /// In en, this message translates to:
  /// **'The twonly server no longer accepts this account, so you can\'t send or receive messages anymore. Your chats, photos and videos are still on this device. Save the ones you want to keep, then register a new account. Registering again deletes everything on this device.'**
  String get reregistrationRequiredBody;

  /// No description provided for @reregistrationRequiredBar.
  ///
  /// In en, this message translates to:
  /// **'This account no longer works. Save your media, then register again.'**
  String get reregistrationRequiredBar;

  /// No description provided for @reregistrationRequiredButton.
  ///
  /// In en, this message translates to:
  /// **'Register again'**
  String get reregistrationRequiredButton;

  /// No description provided for @reregistrationRequiredConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this account on this device?'**
  String get reregistrationRequiredConfirmTitle;

  /// No description provided for @reregistrationRequiredConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'All chats, photos and videos on this device will be deleted. Save everything you want to keep before you continue.'**
  String get reregistrationRequiredConfirmBody;

  /// No description provided for @selectEmoji.
  ///
  /// In en, this message translates to:
  /// **'Select Emoji'**
  String get selectEmoji;

  /// No description provided for @subscriptionManage.
  ///
  /// In en, this message translates to:
  /// **'Manage subscription'**
  String get subscriptionManage;

  /// No description provided for @subscriptionPlanUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This plan is currently not available in your App Store or Play Store country.'**
  String get subscriptionPlanUnavailable;

  /// No description provided for @subscriptionBenefitsTitleUpgrade.
  ///
  /// In en, this message translates to:
  /// **'Get more out of twonly'**
  String get subscriptionBenefitsTitleUpgrade;

  /// No description provided for @subscriptionBenefitsTitleCurrent.
  ///
  /// In en, this message translates to:
  /// **'Everything in your plan'**
  String get subscriptionBenefitsTitleCurrent;

  /// No description provided for @subscriptionPlanMemories.
  ///
  /// In en, this message translates to:
  /// **'Memories storage'**
  String get subscriptionPlanMemories;

  /// No description provided for @subscriptionPlanPlusUsers.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{friend gets Plus} other{friends get Plus}}'**
  String subscriptionPlanPlusUsers(int count);

  /// No description provided for @subscriptionBenefitMemoriesBackup.
  ///
  /// In en, this message translates to:
  /// **'Encrypted Memories backup'**
  String get subscriptionBenefitMemoriesBackup;

  /// No description provided for @subscriptionBenefitRestoreFlames.
  ///
  /// In en, this message translates to:
  /// **'Restore lost flames'**
  String get subscriptionBenefitRestoreFlames;

  /// No description provided for @subscriptionBenefitOnVacation.
  ///
  /// In en, this message translates to:
  /// **'Vacation mode for your flames'**
  String get subscriptionBenefitOnVacation;

  /// No description provided for @subscriptionBenefitStreakIcon.
  ///
  /// In en, this message translates to:
  /// **'Your own streak icon'**
  String get subscriptionBenefitStreakIcon;

  /// No description provided for @subscriptionBenefitChatDesign.
  ///
  /// In en, this message translates to:
  /// **'Your own design for every chat'**
  String get subscriptionBenefitChatDesign;

  /// No description provided for @subscriptionBenefitSupport.
  ///
  /// In en, this message translates to:
  /// **'Support twonly'**
  String get subscriptionBenefitSupport;

  /// No description provided for @subscriptionCompareTitle.
  ///
  /// In en, this message translates to:
  /// **'Pro or Family?'**
  String get subscriptionCompareTitle;

  /// No description provided for @subscriptionPlusNote.
  ///
  /// In en, this message translates to:
  /// **'Plus users get everything above, but only {size} of Memories storage.'**
  String subscriptionPlusNote(String size);

  /// No description provided for @subscriptionPlanForFriends.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{For you and 1 friend} other{For you and {count} friends}}'**
  String subscriptionPlanForFriends(int count);

  /// No description provided for @subscriptionHeroSupport.
  ///
  /// In en, this message translates to:
  /// **'No ads, and your data is never sold. Subscriptions are what keep twonly running and independent.'**
  String get subscriptionHeroSupport;

  /// No description provided for @subscriptionHeroThanks.
  ///
  /// In en, this message translates to:
  /// **'Thank you! Your plan keeps twonly free of ads and independent.'**
  String get subscriptionHeroThanks;

  /// No description provided for @subscriptionCompareSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Every plan includes Plus spots: friends you add get everything above too, at no cost to them.'**
  String get subscriptionCompareSubtitle;

  /// No description provided for @subscriptionOwnPlanTitle.
  ///
  /// In en, this message translates to:
  /// **'Get your own plan'**
  String get subscriptionOwnPlanTitle;

  /// No description provided for @subscriptionOwnPlanSubtitle.
  ///
  /// In en, this message translates to:
  /// **'With your own plan you get more Memories storage and can give Plus to your friends yourself.'**
  String get subscriptionOwnPlanSubtitle;

  /// No description provided for @subscriptionBestValue.
  ///
  /// In en, this message translates to:
  /// **'Best value'**
  String get subscriptionBestValue;

  /// No description provided for @subscriptionPricePerMonth.
  ///
  /// In en, this message translates to:
  /// **'{price} / month'**
  String subscriptionPricePerMonth(String price);

  /// No description provided for @subscriptionPricePerPerson.
  ///
  /// In en, this message translates to:
  /// **'{price} per person / month'**
  String subscriptionPricePerPerson(String price);

  /// No description provided for @subscriptionYearlySave.
  ///
  /// In en, this message translates to:
  /// **'save {percent}%'**
  String subscriptionYearlySave(int percent);

  /// No description provided for @subscriptionLimitFileSize.
  ///
  /// In en, this message translates to:
  /// **'File size'**
  String get subscriptionLimitFileSize;

  /// No description provided for @subscriptionBenefitFileSizeDesc.
  ///
  /// In en, this message translates to:
  /// **'The largest single photo or video you can send. A higher limit lets you record longer videos.'**
  String get subscriptionBenefitFileSizeDesc;

  /// No description provided for @subscriptionBenefitInTransitDesc.
  ///
  /// In en, this message translates to:
  /// **'Media you send stays on the server until every recipient has downloaded it, and counts toward this limit until then.'**
  String get subscriptionBenefitInTransitDesc;

  /// No description provided for @subscriptionLimitInTransit.
  ///
  /// In en, this message translates to:
  /// **'Media in transit'**
  String get subscriptionLimitInTransit;

  /// No description provided for @subscriptionPlusSpotsFree.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 Plus spot free} other{{count} Plus spots free}}'**
  String subscriptionPlusSpotsFree(int count);

  /// No description provided for @subscriptionPlusSpotsFull.
  ///
  /// In en, this message translates to:
  /// **'All Plus spots in use'**
  String get subscriptionPlusSpotsFull;

  /// No description provided for @dragToZoom.
  ///
  /// In en, this message translates to:
  /// **'Drag to Zoom'**
  String get dragToZoom;

  /// No description provided for @onboardingProfileSelectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose your\nsetup path'**
  String get onboardingProfileSelectionTitle;

  /// No description provided for @onboardingProfileSelectionSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose how you want to configure your security and privacy settings.'**
  String get onboardingProfileSelectionSubtitle;

  /// No description provided for @onboardingProfileSelectionDefaultTitle.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get onboardingProfileSelectionDefaultTitle;

  /// No description provided for @onboardingProfileSelectionDefaultDesc.
  ///
  /// In en, this message translates to:
  /// **'Instantly applies recommended settings so you can start using the app.'**
  String get onboardingProfileSelectionDefaultDesc;

  /// No description provided for @onboardingProfileSelectionDefaultBadge.
  ///
  /// In en, this message translates to:
  /// **'Fast Setup'**
  String get onboardingProfileSelectionDefaultBadge;

  /// No description provided for @onboardingProfileSelectionCustomizeTitle.
  ///
  /// In en, this message translates to:
  /// **'Customize'**
  String get onboardingProfileSelectionCustomizeTitle;

  /// No description provided for @onboardingProfileSelectionCustomizeDesc.
  ///
  /// In en, this message translates to:
  /// **'Step-by-step setup so you can decide for yourself.'**
  String get onboardingProfileSelectionCustomizeDesc;

  /// No description provided for @replyFlameRestored.
  ///
  /// In en, this message translates to:
  /// **'Flames restored'**
  String get replyFlameRestored;

  /// No description provided for @replyAskAFriend.
  ///
  /// In en, this message translates to:
  /// **'Ask a friend'**
  String get replyAskAFriend;

  /// No description provided for @unverifiedWarningButton.
  ///
  /// In en, this message translates to:
  /// **'Verify now'**
  String get unverifiedWarningButton;

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @galleryDisableWarningTitle.
  ///
  /// In en, this message translates to:
  /// **'Disable gallery saving?'**
  String get galleryDisableWarningTitle;

  /// No description provided for @galleryDisableWarningBody.
  ///
  /// In en, this message translates to:
  /// **'If you disable this, your media files will not be saved to your gallery and could be permanently lost if twonly is removed or has an issue, as media files are not yet backed up.'**
  String get galleryDisableWarningBody;

  /// No description provided for @galleryDisableWarningConfirm.
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get galleryDisableWarningConfirm;

  /// No description provided for @settingsStorageScanGalleryTitle.
  ///
  /// In en, this message translates to:
  /// **'Import from Gallery'**
  String get settingsStorageScanGalleryTitle;

  /// No description provided for @importGalleryDeselectAll.
  ///
  /// In en, this message translates to:
  /// **'Deselect all'**
  String get importGalleryDeselectAll;

  /// No description provided for @importGallerySelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get importGallerySelectAll;

  /// No description provided for @importGalleryPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Permission to access your gallery is required to import previous twonly media files.'**
  String get importGalleryPermissionRequired;

  /// No description provided for @importGalleryPermissionError.
  ///
  /// In en, this message translates to:
  /// **'An error occurred while requesting permission: {error}'**
  String importGalleryPermissionError(Object error);

  /// No description provided for @importGalleryLoadError.
  ///
  /// In en, this message translates to:
  /// **'Failed to load assets: {error}'**
  String importGalleryLoadError(Object error);

  /// No description provided for @importGalleryGrantAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant Access'**
  String get importGalleryGrantAccess;

  /// No description provided for @importGalleryOpenSettings.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get importGalleryOpenSettings;

  /// No description provided for @importGalleryPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Permission to access gallery denied.'**
  String get importGalleryPermissionDenied;

  /// No description provided for @importGalleryTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get importGalleryTryAgain;

  /// No description provided for @importGalleryAlbumNotFound.
  ///
  /// In en, this message translates to:
  /// **'\"twonly\" album not found'**
  String get importGalleryAlbumNotFound;

  /// No description provided for @importGalleryAlbumNotFoundDesc.
  ///
  /// In en, this message translates to:
  /// **'If you don\'t have this album yet, you can also create it to import photos into twonly.'**
  String get importGalleryAlbumNotFoundDesc;

  /// No description provided for @importGalleryNoImagesFound.
  ///
  /// In en, this message translates to:
  /// **'No images found'**
  String get importGalleryNoImagesFound;

  /// No description provided for @importGalleryNoImagesFoundDesc.
  ///
  /// In en, this message translates to:
  /// **'There are no images on your device.'**
  String get importGalleryNoImagesFoundDesc;

  /// No description provided for @importGalleryFilterTwonly.
  ///
  /// In en, this message translates to:
  /// **'Only show the twonly-Album'**
  String get importGalleryFilterTwonly;

  /// No description provided for @importGalleryRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get importGalleryRefresh;

  /// No description provided for @importGalleryImportCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Import 1 item} other{Import {count} items}}'**
  String importGalleryImportCount(num count);

  /// No description provided for @importGalleryProgressTitle.
  ///
  /// In en, this message translates to:
  /// **'Importing your memories'**
  String get importGalleryProgressTitle;

  /// No description provided for @importGalleryProgressHint.
  ///
  /// In en, this message translates to:
  /// **'Keep twonly open until the import is finished.'**
  String get importGalleryProgressHint;

  /// No description provided for @importGalleryProgressCount.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String importGalleryProgressCount(int done, int total);

  /// No description provided for @importGalleryStop.
  ///
  /// In en, this message translates to:
  /// **'Stop import'**
  String get importGalleryStop;

  /// No description provided for @importGalleryStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get importGalleryStopping;

  /// No description provided for @importGalleryDoneTitle.
  ///
  /// In en, this message translates to:
  /// **'Import complete'**
  String get importGalleryDoneTitle;

  /// No description provided for @importGalleryStoppedTitle.
  ///
  /// In en, this message translates to:
  /// **'Import stopped'**
  String get importGalleryStoppedTitle;

  /// No description provided for @importGalleryImportedLabel.
  ///
  /// In en, this message translates to:
  /// **'Imported'**
  String get importGalleryImportedLabel;

  /// No description provided for @importGalleryFailedLabel.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get importGalleryFailedLabel;

  /// No description provided for @importGalleryRemainingLabel.
  ///
  /// In en, this message translates to:
  /// **'Remaining'**
  String get importGalleryRemainingLabel;

  /// No description provided for @importGalleryDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get importGalleryDone;

  /// No description provided for @emptyChatListTitle.
  ///
  /// In en, this message translates to:
  /// **'Find your friends'**
  String get emptyChatListTitle;

  /// No description provided for @emptyChatListDesc.
  ///
  /// In en, this message translates to:
  /// **'Let friends scan your QR code, or share them your profile.'**
  String get emptyChatListDesc;

  /// No description provided for @emptyChatListShareBtn.
  ///
  /// In en, this message translates to:
  /// **'Share your profile'**
  String get emptyChatListShareBtn;

  /// No description provided for @emptyChatListScanBtn.
  ///
  /// In en, this message translates to:
  /// **'QR Code'**
  String get emptyChatListScanBtn;

  /// No description provided for @emptyChatListAddUsernameBtn.
  ///
  /// In en, this message translates to:
  /// **'By Username'**
  String get emptyChatListAddUsernameBtn;

  /// No description provided for @avatarPartSkin.
  ///
  /// In en, this message translates to:
  /// **'Skin tone'**
  String get avatarPartSkin;

  /// No description provided for @avatarPartEyes.
  ///
  /// In en, this message translates to:
  /// **'Eyes'**
  String get avatarPartEyes;

  /// No description provided for @avatarPartEyebrows.
  ///
  /// In en, this message translates to:
  /// **'Eyebrows'**
  String get avatarPartEyebrows;

  /// No description provided for @avatarPartNose.
  ///
  /// In en, this message translates to:
  /// **'Nose'**
  String get avatarPartNose;

  /// No description provided for @avatarPartMouth.
  ///
  /// In en, this message translates to:
  /// **'Mouth'**
  String get avatarPartMouth;

  /// No description provided for @avatarPartHair.
  ///
  /// In en, this message translates to:
  /// **'Hairstyle'**
  String get avatarPartHair;

  /// No description provided for @avatarPartHairColor.
  ///
  /// In en, this message translates to:
  /// **'Hair color'**
  String get avatarPartHairColor;

  /// No description provided for @avatarPartFacialHair.
  ///
  /// In en, this message translates to:
  /// **'Facial hair'**
  String get avatarPartFacialHair;

  /// No description provided for @avatarPartFacialHairColor.
  ///
  /// In en, this message translates to:
  /// **'Facial hair color'**
  String get avatarPartFacialHairColor;

  /// No description provided for @avatarPartOutfit.
  ///
  /// In en, this message translates to:
  /// **'Outfit'**
  String get avatarPartOutfit;

  /// No description provided for @avatarPartOutfitColor.
  ///
  /// In en, this message translates to:
  /// **'Outfit color'**
  String get avatarPartOutfitColor;

  /// No description provided for @avatarPartAccessories.
  ///
  /// In en, this message translates to:
  /// **'Accessories'**
  String get avatarPartAccessories;

  /// No description provided for @avatarPartShape.
  ///
  /// In en, this message translates to:
  /// **'Face shape'**
  String get avatarPartShape;

  /// No description provided for @avatarPartSkinDetail.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get avatarPartSkinDetail;

  /// No description provided for @avatarPartEyeColor.
  ///
  /// In en, this message translates to:
  /// **'Eye color'**
  String get avatarPartEyeColor;

  /// No description provided for @avatarPartEyeMakeup.
  ///
  /// In en, this message translates to:
  /// **'Makeup'**
  String get avatarPartEyeMakeup;

  /// No description provided for @avatarPartBrowColor.
  ///
  /// In en, this message translates to:
  /// **'Brow color'**
  String get avatarPartBrowColor;

  /// No description provided for @avatarPartLipstick.
  ///
  /// In en, this message translates to:
  /// **'Lipstick'**
  String get avatarPartLipstick;

  /// No description provided for @avatarPartHairEffect.
  ///
  /// In en, this message translates to:
  /// **'Style'**
  String get avatarPartHairEffect;

  /// No description provided for @avatarPartHairAccent.
  ///
  /// In en, this message translates to:
  /// **'Accent'**
  String get avatarPartHairAccent;

  /// No description provided for @avatarPartHeadwear.
  ///
  /// In en, this message translates to:
  /// **'Headwear'**
  String get avatarPartHeadwear;

  /// No description provided for @avatarPartHeadwearColor.
  ///
  /// In en, this message translates to:
  /// **'Hat color'**
  String get avatarPartHeadwearColor;

  /// No description provided for @avatarPartEarrings.
  ///
  /// In en, this message translates to:
  /// **'Earrings'**
  String get avatarPartEarrings;

  /// No description provided for @avatarPartPiercing.
  ///
  /// In en, this message translates to:
  /// **'Piercings'**
  String get avatarPartPiercing;

  /// No description provided for @avatarPartGlasses.
  ///
  /// In en, this message translates to:
  /// **'Glasses'**
  String get avatarPartGlasses;

  /// No description provided for @avatarPartMatchHair.
  ///
  /// In en, this message translates to:
  /// **'Match hair'**
  String get avatarPartMatchHair;

  /// No description provided for @avatarPartNothing.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get avatarPartNothing;

  /// No description provided for @avatarCustomizeRandomize.
  ///
  /// In en, this message translates to:
  /// **'Randomize'**
  String get avatarCustomizeRandomize;

  /// No description provided for @avatarCustomizeReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get avatarCustomizeReset;

  /// No description provided for @passwordlessRecovery.
  ///
  /// In en, this message translates to:
  /// **'Trusted Friends'**
  String get passwordlessRecovery;

  /// No description provided for @passwordlessRecoveryNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'Not configured'**
  String get passwordlessRecoveryNotConfigured;

  /// No description provided for @passwordlessRecoveryTestPin.
  ///
  /// In en, this message translates to:
  /// **'Test PIN'**
  String get passwordlessRecoveryTestPin;

  /// No description provided for @passwordlessRecoveryTestPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Test PIN'**
  String get passwordlessRecoveryTestPinTitle;

  /// No description provided for @passwordlessRecoveryTestPinHint.
  ///
  /// In en, this message translates to:
  /// **'Enter your PIN'**
  String get passwordlessRecoveryTestPinHint;

  /// No description provided for @passwordlessRecoveryTestPinCorrect.
  ///
  /// In en, this message translates to:
  /// **'PIN is correct!'**
  String get passwordlessRecoveryTestPinCorrect;

  /// No description provided for @passwordlessRecoveryTestPinIncorrect.
  ///
  /// In en, this message translates to:
  /// **'Incorrect PIN.'**
  String get passwordlessRecoveryTestPinIncorrect;

  /// No description provided for @passwordlessRecoveryTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get passwordlessRecoveryTest;

  /// No description provided for @passwordlessRecoverySecondFactorNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get passwordlessRecoverySecondFactorNone;

  /// No description provided for @passwordlessRecoverySecondFactorEmailLabel.
  ///
  /// In en, this message translates to:
  /// **'Email ({email})'**
  String passwordlessRecoverySecondFactorEmailLabel(Object email);

  /// No description provided for @passwordlessRecoverySecondFactorPin.
  ///
  /// In en, this message translates to:
  /// **'PIN'**
  String get passwordlessRecoverySecondFactorPin;

  /// No description provided for @passwordlessRecoverySecondFactorEmail.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get passwordlessRecoverySecondFactorEmail;

  /// No description provided for @passwordlessRecoveryModify.
  ///
  /// In en, this message translates to:
  /// **'Modify Recovery Settings'**
  String get passwordlessRecoveryModify;

  /// No description provided for @passwordlessRecoveryModifyDesc.
  ///
  /// In en, this message translates to:
  /// **'Update your recovery configuration'**
  String get passwordlessRecoveryModifyDesc;

  /// No description provided for @passwordlessRecoverySecondFactor.
  ///
  /// In en, this message translates to:
  /// **'Second Factor'**
  String get passwordlessRecoverySecondFactor;

  /// No description provided for @passwordlessRecoveryNoFriendsFound.
  ///
  /// In en, this message translates to:
  /// **'No trusted friends found.'**
  String get passwordlessRecoveryNoFriendsFound;

  /// No description provided for @passwordlessRecoveryActiveFriends.
  ///
  /// In en, this message translates to:
  /// **'Active Friends'**
  String get passwordlessRecoveryActiveFriends;

  /// No description provided for @passwordlessRecoveryActiveFriendsDesc.
  ///
  /// In en, this message translates to:
  /// **'These trusted friends are actively using twonly and can probably help you recover your account.'**
  String get passwordlessRecoveryActiveFriendsDesc;

  /// No description provided for @passwordlessRecoveryInactiveFriends.
  ///
  /// In en, this message translates to:
  /// **'Inactive Friends'**
  String get passwordlessRecoveryInactiveFriends;

  /// No description provided for @passwordlessRecoveryInactiveFriendsDesc.
  ///
  /// In en, this message translates to:
  /// **'These friends either have not yet received their share or do not use twonly actively anymore, which could mean that they maybe cannot help.'**
  String get passwordlessRecoveryInactiveFriendsDesc;

  /// No description provided for @passwordlessRecoveryEnableSuccess.
  ///
  /// In en, this message translates to:
  /// **'Trusted Friends successfully set up!'**
  String get passwordlessRecoveryEnableSuccess;

  /// No description provided for @passwordlessRecoveryEnterPin.
  ///
  /// In en, this message translates to:
  /// **'Please enter a PIN.'**
  String get passwordlessRecoveryEnterPin;

  /// No description provided for @passwordlessRecoveryEnterEmail.
  ///
  /// In en, this message translates to:
  /// **'Please enter an email address.'**
  String get passwordlessRecoveryEnterEmail;

  /// No description provided for @passwordlessRecoveryEnableBtn.
  ///
  /// In en, this message translates to:
  /// **'Enable Trusted Friends'**
  String get passwordlessRecoveryEnableBtn;

  /// No description provided for @passwordlessRecoveryRecoverBtn.
  ///
  /// In en, this message translates to:
  /// **'Recover via Trusted Friends'**
  String get passwordlessRecoveryRecoverBtn;

  /// No description provided for @passwordlessRecoveryModifyBtn.
  ///
  /// In en, this message translates to:
  /// **'Modify Trusted Friends'**
  String get passwordlessRecoveryModifyBtn;

  /// No description provided for @passwordlessRecoveryStatusEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled • {count} trusted friends'**
  String passwordlessRecoveryStatusEnabled(num count);

  /// No description provided for @passwordlessRecoveryInfoHowItWorks.
  ///
  /// In en, this message translates to:
  /// **'How it works'**
  String get passwordlessRecoveryInfoHowItWorks;

  /// No description provided for @passwordlessRecoveryInfoHowItWorksDesc.
  ///
  /// In en, this message translates to:
  /// **'twonly operates without phone numbers, which is why we rely on a decentralized recovery mechanism. Using Shamir\'s Secret Sharing, your cryptographic identity is split into independent shares and distributed among your trusted friends. To restore access, a predefined number of these friends must combine their shares.'**
  String get passwordlessRecoveryInfoHowItWorksDesc;

  /// No description provided for @passwordlessRecoveryInfoWhySecondFactor.
  ///
  /// In en, this message translates to:
  /// **'Why a Second Factor?'**
  String get passwordlessRecoveryInfoWhySecondFactor;

  /// No description provided for @passwordlessRecoveryInfoWhySecondFactorDesc.
  ///
  /// In en, this message translates to:
  /// **'The second factor (Email or PIN) provides important additional protection. Even if your friends were to secretly team up, they still couldn\'t access your account without this second factor.'**
  String get passwordlessRecoveryInfoWhySecondFactorDesc;

  /// No description provided for @passwordlessRecoveryInfoGotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get passwordlessRecoveryInfoGotIt;

  /// No description provided for @passwordlessRecoveryMethod.
  ///
  /// In en, this message translates to:
  /// **'Second factor method'**
  String get passwordlessRecoveryMethod;

  /// No description provided for @passwordlessRecoveryMethodNoneDesc.
  ///
  /// In en, this message translates to:
  /// **'Without second-factor, your friends could collaborate to recover your account. Therefore, it is recommended to configure a second-factor.'**
  String get passwordlessRecoveryMethodNoneDesc;

  /// No description provided for @passwordlessRecoveryMethodPinHint.
  ///
  /// In en, this message translates to:
  /// **'Enter PIN'**
  String get passwordlessRecoveryMethodPinHint;

  /// No description provided for @passwordlessRecoveryMethodEmailHint.
  ///
  /// In en, this message translates to:
  /// **'Enter recovery email address'**
  String get passwordlessRecoveryMethodEmailHint;

  /// No description provided for @passwordlessRecoveryMethodEmailDesc.
  ///
  /// In en, this message translates to:
  /// **'Your email address is *never stored on the server* and is only sent to it in the event of a recovery.'**
  String get passwordlessRecoveryMethodEmailDesc;

  /// No description provided for @passwordlessRecoveryThresholdDesc.
  ///
  /// In en, this message translates to:
  /// **'To recover your account you need {count} of your selected trusted friends.'**
  String passwordlessRecoveryThresholdDesc(num count);

  /// No description provided for @passwordlessRecoveryThresholdTitle.
  ///
  /// In en, this message translates to:
  /// **'Required trusted friends for recovery'**
  String get passwordlessRecoveryThresholdTitle;

  /// No description provided for @passwordlessRecoverySelectFriendsNeeded.
  ///
  /// In en, this message translates to:
  /// **'Select friends ({count} more needed)'**
  String passwordlessRecoverySelectFriendsNeeded(num count);

  /// No description provided for @passwordlessRecoverySelectFriends.
  ///
  /// In en, this message translates to:
  /// **'Select trusted friends'**
  String get passwordlessRecoverySelectFriends;

  /// No description provided for @passwordlessRecoveryTrustedFriends.
  ///
  /// In en, this message translates to:
  /// **'Account recovery'**
  String get passwordlessRecoveryTrustedFriends;

  /// No description provided for @passwordlessRecoveryDoneBtn.
  ///
  /// In en, this message translates to:
  /// **'Done ({count})'**
  String passwordlessRecoveryDoneBtn(num count);

  /// No description provided for @passwordlessRecoveryNoFriendsSelected.
  ///
  /// In en, this message translates to:
  /// **'No trusted friends selected yet'**
  String get passwordlessRecoveryNoFriendsSelected;

  /// No description provided for @passwordlessRecoverySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Recover your identity without a password.'**
  String get passwordlessRecoverySubtitle;

  /// No description provided for @recoverPasswordlessExplanation.
  ///
  /// In en, this message translates to:
  /// **'If enabled, you can recover your account by asking your selected friends to help you.'**
  String get recoverPasswordlessExplanation;

  /// No description provided for @recoverPasswordlessNotificationCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable notifications'**
  String get recoverPasswordlessNotificationCardTitle;

  /// No description provided for @recoverPasswordlessNotificationCardSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Get notified when a friend has helped you recover your account.'**
  String get recoverPasswordlessNotificationCardSubtitle;

  /// No description provided for @recoverPasswordlessNotificationCardBtn.
  ///
  /// In en, this message translates to:
  /// **'Enable push notifications'**
  String get recoverPasswordlessNotificationCardBtn;

  /// No description provided for @recoverPasswordlessQrInstructions.
  ///
  /// In en, this message translates to:
  /// **'Let friends scan the QR code or share the link.'**
  String get recoverPasswordlessQrInstructions;

  /// No description provided for @recoverPasswordlessShareBtn.
  ///
  /// In en, this message translates to:
  /// **'Share link'**
  String get recoverPasswordlessShareBtn;

  /// No description provided for @passwordlessRecoveryNoShareStored.
  ///
  /// In en, this message translates to:
  /// **'No recovery share stored for this contact.'**
  String get passwordlessRecoveryNoShareStored;

  /// No description provided for @passwordlessRecoveryEmailSent.
  ///
  /// In en, this message translates to:
  /// **'Recovery email sent!'**
  String get passwordlessRecoveryEmailSent;

  /// No description provided for @passwordlessRecoveryShareSent.
  ///
  /// In en, this message translates to:
  /// **'Recovery share sent!'**
  String get passwordlessRecoveryShareSent;

  /// No description provided for @passwordlessRecoveryAuthReason.
  ///
  /// In en, this message translates to:
  /// **'Authenticate to send your recovery share'**
  String get passwordlessRecoveryAuthReason;

  /// No description provided for @passwordlessRecoveryAuthFailed.
  ///
  /// In en, this message translates to:
  /// **'Authentication failed, the recovery share was not sent.'**
  String get passwordlessRecoveryAuthFailed;

  /// No description provided for @passwordlessRecoveryNetworkError.
  ///
  /// In en, this message translates to:
  /// **'Network error, please ensure you have internet'**
  String get passwordlessRecoveryNetworkError;

  /// No description provided for @passwordlessRecoveryInvalidEmail.
  ///
  /// In en, this message translates to:
  /// **'The email address is invalid.'**
  String get passwordlessRecoveryInvalidEmail;

  /// No description provided for @passwordlessRecoveryResendEmail.
  ///
  /// In en, this message translates to:
  /// **'Resend recovery email'**
  String get passwordlessRecoveryResendEmail;

  /// No description provided for @passwordlessRecoveryHelpAFriend.
  ///
  /// In en, this message translates to:
  /// **'Help a Friend'**
  String get passwordlessRecoveryHelpAFriend;

  /// No description provided for @passwordlessRecoverySelectContactDesc.
  ///
  /// In en, this message translates to:
  /// **'Please select the contact who requested recovery below to send them their recovery key.'**
  String get passwordlessRecoverySelectContactDesc;

  /// No description provided for @passwordlessRecoverySearchContacts.
  ///
  /// In en, this message translates to:
  /// **'Search contacts...'**
  String get passwordlessRecoverySearchContacts;

  /// No description provided for @passwordlessRecoveryNoContactsFound.
  ///
  /// In en, this message translates to:
  /// **'No contacts found'**
  String get passwordlessRecoveryNoContactsFound;

  /// No description provided for @passwordlessRecoveryCantHelpHim.
  ///
  /// In en, this message translates to:
  /// **'You can\'t help this person'**
  String get passwordlessRecoveryCantHelpHim;

  /// No description provided for @passwordlessRecoveryDoesAskedYou.
  ///
  /// In en, this message translates to:
  /// **'Has {username} asked you?'**
  String passwordlessRecoveryDoesAskedYou(Object username);

  /// No description provided for @passwordlessRecoveryVerifySourceDesc.
  ///
  /// In en, this message translates to:
  /// **'Please make sure this request really came from this person. If in doubt, ask them via another channel!'**
  String get passwordlessRecoveryVerifySourceDesc;

  /// No description provided for @passwordlessRecoveryNo.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get passwordlessRecoveryNo;

  /// No description provided for @passwordlessRecoveryYes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get passwordlessRecoveryYes;

  /// No description provided for @passwordlessRecoveryYesWithTimer.
  ///
  /// In en, this message translates to:
  /// **'Yes ({seconds}s)'**
  String passwordlessRecoveryYesWithTimer(Object seconds);

  /// No description provided for @recoverPasswordlessSharesReceived.
  ///
  /// In en, this message translates to:
  /// **'{received} out of {threshold} friends have helped'**
  String recoverPasswordlessSharesReceived(Object received, Object threshold);

  /// No description provided for @recoverPasswordlessRecoverNowBtn.
  ///
  /// In en, this message translates to:
  /// **'Recover now'**
  String get recoverPasswordlessRecoverNowBtn;

  /// No description provided for @recoverPasswordlessSharesIgnored.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 share was ignored because it was a duplicate or did not match.} other{{count} shares were ignored because they were duplicates or did not match.}}'**
  String recoverPasswordlessSharesIgnored(int count);

  /// No description provided for @recoverPasswordlessSharesDoNotFit.
  ///
  /// In en, this message translates to:
  /// **'The shares received so far do not fit together. Waiting for more friends to help.'**
  String get recoverPasswordlessSharesDoNotFit;

  /// No description provided for @recoverPasswordlessTooManyShares.
  ///
  /// In en, this message translates to:
  /// **'Too many conflicting shares arrived. Start over and share the new link only with friends you trust.'**
  String get recoverPasswordlessTooManyShares;

  /// No description provided for @passwordlessRecoveryWrongAccount.
  ///
  /// In en, this message translates to:
  /// **'These shares do not match the account on the server. Waiting for more friends to help.'**
  String get passwordlessRecoveryWrongAccount;

  /// No description provided for @passwordlessRecoveryStartOver.
  ///
  /// In en, this message translates to:
  /// **'Start over'**
  String get passwordlessRecoveryStartOver;

  /// No description provided for @passwordlessRecoveryStartOverBody.
  ///
  /// In en, this message translates to:
  /// **'This creates a new recovery link. Shares received so far are discarded, so your friends have to send theirs again.'**
  String get passwordlessRecoveryStartOverBody;

  /// No description provided for @passwordlessRecoveryLinkExpired.
  ///
  /// In en, this message translates to:
  /// **'Your recovery link expired after 7 days. Share the new link with your friends.'**
  String get passwordlessRecoveryLinkExpired;

  /// No description provided for @memoriesBackupLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Cloud backup limit reached! Please upgrade your plan or free up space.'**
  String get memoriesBackupLimitReached;

  /// No description provided for @settingsStorageLocal.
  ///
  /// In en, this message translates to:
  /// **'Local storage'**
  String get settingsStorageLocal;

  /// No description provided for @settingsStorageNoCloudBackupCard.
  ///
  /// In en, this message translates to:
  /// **'Back up your memories to the cloud to free up local space and ensure you never lose your pictures. All end-to-end encrypted.'**
  String get settingsStorageNoCloudBackupCard;

  /// No description provided for @galleryActionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get galleryActionSave;

  /// No description provided for @galleryActionExport.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get galleryActionExport;

  /// No description provided for @galleryActionFavorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get galleryActionFavorite;

  /// No description provided for @galleryActionUnfavorite.
  ///
  /// In en, this message translates to:
  /// **'Unfavorite'**
  String get galleryActionUnfavorite;

  /// No description provided for @galleryActionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get galleryActionDelete;

  /// No description provided for @galleryActionShare.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get galleryActionShare;

  /// No description provided for @settingsStorageHidePromo.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get settingsStorageHidePromo;

  /// No description provided for @memoriesBackupTitle.
  ///
  /// In en, this message translates to:
  /// **'Memories Backup'**
  String get memoriesBackupTitle;

  /// No description provided for @memoriesBackupUsageOf.
  ///
  /// In en, this message translates to:
  /// **'of {max}'**
  String memoriesBackupUsageOf(String max);

  /// No description provided for @memoriesBackupCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 memory in the cloud} other {{count} memories in the cloud}}'**
  String memoriesBackupCount(int count);

  /// No description provided for @memoriesBackupPercentUsed.
  ///
  /// In en, this message translates to:
  /// **'{percent}% used'**
  String memoriesBackupPercentUsed(String percent);

  /// No description provided for @memoriesBackupUploading.
  ///
  /// In en, this message translates to:
  /// **'Uploading {current} of {total}'**
  String memoriesBackupUploading(int current, int total);

  /// No description provided for @memoriesBackupDisableSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Deletes your backed up memories from the cloud.'**
  String get memoriesBackupDisableSubtitle;

  /// No description provided for @settingsHelpNews.
  ///
  /// In en, this message translates to:
  /// **'News'**
  String get settingsHelpNews;

  /// No description provided for @settingsStorageDeleteLocal.
  ///
  /// In en, this message translates to:
  /// **'Delete locally'**
  String get settingsStorageDeleteLocal;

  /// No description provided for @settingsStorageDeleteCompletely.
  ///
  /// In en, this message translates to:
  /// **'Delete completely'**
  String get settingsStorageDeleteCompletely;

  /// No description provided for @settingsStorageContents.
  ///
  /// In en, this message translates to:
  /// **'Free up space'**
  String get settingsStorageContents;

  /// No description provided for @settingsStorageFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get settingsStorageFilterAll;

  /// No description provided for @settingsStorageSortStorage.
  ///
  /// In en, this message translates to:
  /// **'Occupied storage'**
  String get settingsStorageSortStorage;

  /// No description provided for @settingsStorageSortNewest.
  ///
  /// In en, this message translates to:
  /// **'Newest'**
  String get settingsStorageSortNewest;

  /// No description provided for @settingsStorageSortOldest.
  ///
  /// In en, this message translates to:
  /// **'Oldest'**
  String get settingsStorageSortOldest;

  /// No description provided for @settingsStorageNoContents.
  ///
  /// In en, this message translates to:
  /// **'No storage contents found.'**
  String get settingsStorageNoContents;

  /// No description provided for @settingsStorageCloudOnly.
  ///
  /// In en, this message translates to:
  /// **'Cloud only'**
  String get settingsStorageCloudOnly;

  /// No description provided for @settingsStorageLocalAndCloud.
  ///
  /// In en, this message translates to:
  /// **'Local and cloud'**
  String get settingsStorageLocalAndCloud;

  /// No description provided for @settingsStorageLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Local only'**
  String get settingsStorageLocalOnly;

  /// No description provided for @settingsStorageByChat.
  ///
  /// In en, this message translates to:
  /// **'Storage by chat'**
  String get settingsStorageByChat;

  /// No description provided for @settingsStorageTemporaryMediaDescription.
  ///
  /// In en, this message translates to:
  /// **'Temporary media files are sent media files that have not been stored. They remain on your device until the receiver has received and opened them.'**
  String get settingsStorageTemporaryMediaDescription;

  /// No description provided for @settingsStorageNoChats.
  ///
  /// In en, this message translates to:
  /// **'No chats found.'**
  String get settingsStorageNoChats;

  /// No description provided for @settingsStorageStoredMediaCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 stored file} other {{count} stored files}}'**
  String settingsStorageStoredMediaCount(num count);

  /// No description provided for @settingsStorageTemporaryMediaCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 temporary file} other {{count} temporary files}}'**
  String settingsStorageTemporaryMediaCount(num count);

  /// No description provided for @settingsStorageDisableBackupTitle.
  ///
  /// In en, this message translates to:
  /// **'Disable Backup?'**
  String get settingsStorageDisableBackupTitle;

  /// No description provided for @settingsStorageDisableBackupBody.
  ///
  /// In en, this message translates to:
  /// **'This will delete all backed up memories from the cloud. There {count, plural, =1 {is *1 image*} other {are *{count} images*}} only stored in the cloud that will be *permanently lost*. Are you sure you want to proceed?'**
  String settingsStorageDisableBackupBody(num count);

  /// No description provided for @settingsStorageDisableBackupBtn.
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get settingsStorageDisableBackupBtn;

  /// No description provided for @settingsStorageDisableBackupAction.
  ///
  /// In en, this message translates to:
  /// **'Disable Cloud Backup'**
  String get settingsStorageDisableBackupAction;

  /// No description provided for @settingsStorageSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get settingsStorageSyncNow;

  /// No description provided for @settingsStorageSyncUpToDate.
  ///
  /// In en, this message translates to:
  /// **'All memories are up to date.'**
  String get settingsStorageSyncUpToDate;

  /// No description provided for @restoreLostFlames.
  ///
  /// In en, this message translates to:
  /// **'Restore your {count} lost flames'**
  String restoreLostFlames(int count);

  /// No description provided for @settingsShowRestoreFlameTitle.
  ///
  /// In en, this message translates to:
  /// **'Offer restore'**
  String get settingsShowRestoreFlameTitle;

  /// No description provided for @settingsStreakIconTitle.
  ///
  /// In en, this message translates to:
  /// **'Streak icon'**
  String get settingsStreakIconTitle;

  /// No description provided for @settingsAnimateStreakIcon.
  ///
  /// In en, this message translates to:
  /// **'Animate streak icon'**
  String get settingsAnimateStreakIcon;

  /// No description provided for @streakIconExplanation.
  ///
  /// In en, this message translates to:
  /// **'Shown next to your streaks. Only you see it. Best friends, milestones and vacations keep their own icons.'**
  String get streakIconExplanation;

  /// No description provided for @streakIconMoreEmoji.
  ///
  /// In en, this message translates to:
  /// **'More emoji'**
  String get streakIconMoreEmoji;

  /// No description provided for @streakIconNoAnimation.
  ///
  /// In en, this message translates to:
  /// **'This emoji has no animation.'**
  String get streakIconNoAnimation;

  /// No description provided for @chatDesignTitle.
  ///
  /// In en, this message translates to:
  /// **'Chat design'**
  String get chatDesignTitle;

  /// No description provided for @chatDesignSentBubbles.
  ///
  /// In en, this message translates to:
  /// **'Your bubbles'**
  String get chatDesignSentBubbles;

  /// No description provided for @chatDesignReceivedBubbles.
  ///
  /// In en, this message translates to:
  /// **'Their bubbles'**
  String get chatDesignReceivedBubbles;

  /// No description provided for @chatDesignBackground.
  ///
  /// In en, this message translates to:
  /// **'Background'**
  String get chatDesignBackground;

  /// No description provided for @chatDesignDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get chatDesignDefault;

  /// No description provided for @chatDesignImage.
  ///
  /// In en, this message translates to:
  /// **'Choose an image'**
  String get chatDesignImage;

  /// No description provided for @chatDesignBlurImage.
  ///
  /// In en, this message translates to:
  /// **'Blur image'**
  String get chatDesignBlurImage;

  /// No description provided for @chatDesignApply.
  ///
  /// In en, this message translates to:
  /// **'Apply to this chat'**
  String get chatDesignApply;

  /// No description provided for @chatDesignPreviewReceived.
  ///
  /// In en, this message translates to:
  /// **'Pick a color you like. Nothing changes until you apply it.'**
  String get chatDesignPreviewReceived;

  /// No description provided for @chatDesignPreviewSent.
  ///
  /// In en, this message translates to:
  /// **'Only you will see this design.'**
  String get chatDesignPreviewSent;

  /// No description provided for @contactGroupsTitle.
  ///
  /// In en, this message translates to:
  /// **'Contact Groups'**
  String get contactGroupsTitle;

  /// No description provided for @contactGroupsSubtitleEmpty.
  ///
  /// In en, this message translates to:
  /// **'No visible contact groups selected'**
  String get contactGroupsSubtitleEmpty;

  /// No description provided for @createContactGroup.
  ///
  /// In en, this message translates to:
  /// **'Create contact group'**
  String get createContactGroup;

  /// No description provided for @createShortcut.
  ///
  /// In en, this message translates to:
  /// **'Create shortcut'**
  String get createShortcut;

  /// No description provided for @editContactGroup.
  ///
  /// In en, this message translates to:
  /// **'Edit contact group'**
  String get editContactGroup;

  /// No description provided for @deleteContactGroup.
  ///
  /// In en, this message translates to:
  /// **'Delete contact group'**
  String get deleteContactGroup;

  /// No description provided for @deleteContactGroupConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete this contact group? It will be removed from all contacts and groups.'**
  String get deleteContactGroupConfirmation;

  /// No description provided for @contactGroupTextColor.
  ///
  /// In en, this message translates to:
  /// **'Text color'**
  String get contactGroupTextColor;

  /// No description provided for @contactGroupBackgroundColor.
  ///
  /// In en, this message translates to:
  /// **'Background color'**
  String get contactGroupBackgroundColor;

  /// No description provided for @contactGroupNoBackground.
  ///
  /// In en, this message translates to:
  /// **'No background'**
  String get contactGroupNoBackground;

  /// No description provided for @contactGroupFeatures.
  ///
  /// In en, this message translates to:
  /// **'Features'**
  String get contactGroupFeatures;

  /// No description provided for @contactGroupShowAsLabel.
  ///
  /// In en, this message translates to:
  /// **'Show as visible label'**
  String get contactGroupShowAsLabel;

  /// No description provided for @contactGroupShowAsLabelSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Display this contact group next to its contacts.'**
  String get contactGroupShowAsLabelSubtitle;

  /// No description provided for @contactGroupShowAsShortcut.
  ///
  /// In en, this message translates to:
  /// **'Show as shortcut'**
  String get contactGroupShowAsShortcut;

  /// No description provided for @contactGroupShowAsShortcutSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use its emoji to select all members when sharing.'**
  String get contactGroupShowAsShortcutSubtitle;

  /// No description provided for @contactGroupShortcutNeedsEmoji.
  ///
  /// In en, this message translates to:
  /// **'Select an emoji before enabling the shortcut.'**
  String get contactGroupShortcutNeedsEmoji;

  /// No description provided for @contactGroupMembers.
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get contactGroupMembers;

  /// No description provided for @contactGroupMemberCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No members} =1{1 member} other{{count} members}}'**
  String contactGroupMemberCount(num count);

  /// No description provided for @contactGroupLabelFeature.
  ///
  /// In en, this message translates to:
  /// **'Visible label'**
  String get contactGroupLabelFeature;

  /// No description provided for @contactGroupShortcutFeature.
  ///
  /// In en, this message translates to:
  /// **'Shortcut'**
  String get contactGroupShortcutFeature;

  /// No description provided for @contactGroupSettings.
  ///
  /// In en, this message translates to:
  /// **'Edit contact group'**
  String get contactGroupSettings;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @customColor.
  ///
  /// In en, this message translates to:
  /// **'Custom Color'**
  String get customColor;

  /// No description provided for @hue.
  ///
  /// In en, this message translates to:
  /// **'Hue'**
  String get hue;

  /// No description provided for @saturation.
  ///
  /// In en, this message translates to:
  /// **'Saturation'**
  String get saturation;

  /// No description provided for @brightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get brightness;

  /// No description provided for @settingsAppearancePrimaryColor.
  ///
  /// In en, this message translates to:
  /// **'Primary Color'**
  String get settingsAppearancePrimaryColor;

  /// No description provided for @settingsAppIcon.
  ///
  /// In en, this message translates to:
  /// **'App icon'**
  String get settingsAppIcon;

  /// No description provided for @appIconGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get appIconGreen;

  /// No description provided for @appIconDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get appIconDark;

  /// No description provided for @appIconWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get appIconWhite;

  /// No description provided for @appIconMint.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get appIconMint;

  /// No description provided for @themeSystemDefault.
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get themeSystemDefault;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @backupRecoverySectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Secure Account Access'**
  String get backupRecoverySectionTitle;

  /// No description provided for @backupRecoverySectionDescNone.
  ///
  /// In en, this message translates to:
  /// **'Set up at least one option.'**
  String get backupRecoverySectionDescNone;

  /// No description provided for @backupRecoverySectionDescSome.
  ///
  /// In en, this message translates to:
  /// **'Best to enable both options.'**
  String get backupRecoverySectionDescSome;

  /// No description provided for @backupRecoveryOptionAFriends.
  ///
  /// In en, this message translates to:
  /// **'Via trusted friends'**
  String get backupRecoveryOptionAFriends;

  /// No description provided for @backupRecoveryOptionAMicrocopy.
  ///
  /// In en, this message translates to:
  /// **'Select friends who can help you recover your account.'**
  String get backupRecoveryOptionAMicrocopy;

  /// No description provided for @backupRecoveryOptionBPassword.
  ///
  /// In en, this message translates to:
  /// **'Classic Password'**
  String get backupRecoveryOptionBPassword;

  /// No description provided for @backupRecoveryOptionBMicrocopy.
  ///
  /// In en, this message translates to:
  /// **'Set a password for your access.'**
  String get backupRecoveryOptionBMicrocopy;

  /// No description provided for @backupCloudSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Backup Your Data'**
  String get backupCloudSectionTitle;

  /// No description provided for @backupCloudSectionDesc.
  ///
  /// In en, this message translates to:
  /// **'Backup your content so nothing gets lost.'**
  String get backupCloudSectionDesc;

  /// No description provided for @backupCloudContactsMessages.
  ///
  /// In en, this message translates to:
  /// **'Contacts & Messages'**
  String get backupCloudContactsMessages;

  /// No description provided for @backupCloudImagesMedia.
  ///
  /// In en, this message translates to:
  /// **'Images & Media'**
  String get backupCloudImagesMedia;

  /// No description provided for @backupCloudProBadge.
  ///
  /// In en, this message translates to:
  /// **'Pro'**
  String get backupCloudProBadge;

  /// No description provided for @memoriesAddingToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Adding to favorites...'**
  String get memoriesAddingToFavorites;

  /// No description provided for @memoriesRemovingFromFavorites.
  ///
  /// In en, this message translates to:
  /// **'Removing from favorites...'**
  String get memoriesRemovingFromFavorites;

  /// No description provided for @memoriesDeletingProgress.
  ///
  /// In en, this message translates to:
  /// **'Deleting memories...'**
  String get memoriesDeletingProgress;

  /// No description provided for @memoriesExportingProgress.
  ///
  /// In en, this message translates to:
  /// **'Exporting memories...'**
  String get memoriesExportingProgress;

  /// No description provided for @fileLimitReachedTitle.
  ///
  /// In en, this message translates to:
  /// **'File too large to send'**
  String get fileLimitReachedTitle;

  /// No description provided for @fileLimitReachedDetail.
  ///
  /// In en, this message translates to:
  /// **'This file is {size}, but your plan allows at most {limit} per send.'**
  String fileLimitReachedDetail(String size, String limit);

  /// No description provided for @fileLimitReachedDetailNoSize.
  ///
  /// In en, this message translates to:
  /// **'Your plan allows at most {limit} per send.'**
  String fileLimitReachedDetailNoSize(String limit);

  /// No description provided for @fileLimitReachedHint.
  ///
  /// In en, this message translates to:
  /// **'Record a shorter video and send it again.'**
  String get fileLimitReachedHint;

  /// No description provided for @fileLimitReachedHintFree.
  ///
  /// In en, this message translates to:
  /// **'Record a shorter video, or upgrade your plan to send larger files.'**
  String get fileLimitReachedHintFree;

  /// No description provided for @fileLimitReachedUpgrade.
  ///
  /// In en, this message translates to:
  /// **'Upgrade plan'**
  String get fileLimitReachedUpgrade;

  /// No description provided for @contactGroupUsedByWidget.
  ///
  /// In en, this message translates to:
  /// **'Home screen widget'**
  String get contactGroupUsedByWidget;

  /// No description provided for @contactGroupAddWidgetSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add a widget for this contact group.'**
  String get contactGroupAddWidgetSubtitle;

  /// No description provided for @contactGroupWidgetTutorialTitle.
  ///
  /// In en, this message translates to:
  /// **'Add a home screen widget'**
  String get contactGroupWidgetTutorialTitle;

  /// No description provided for @contactGroupWidgetTutorialAndroidStep1.
  ///
  /// In en, this message translates to:
  /// **'Touch and hold an empty area on your home screen, then tap Widgets.'**
  String get contactGroupWidgetTutorialAndroidStep1;

  /// No description provided for @contactGroupWidgetTutorialAndroidStep2.
  ///
  /// In en, this message translates to:
  /// **'Find twonly, then drag its widget onto your home screen.'**
  String get contactGroupWidgetTutorialAndroidStep2;

  /// No description provided for @contactGroupWidgetTutorialAndroidStep3.
  ///
  /// In en, this message translates to:
  /// **'Select this contact group in the setup screen, then tap Save.'**
  String get contactGroupWidgetTutorialAndroidStep3;

  /// No description provided for @contactGroupWidgetTutorialIosStep1.
  ///
  /// In en, this message translates to:
  /// **'Touch and hold an empty area on your Home Screen, then tap Edit and Add Widget.'**
  String get contactGroupWidgetTutorialIosStep1;

  /// No description provided for @contactGroupWidgetTutorialIosStep2.
  ///
  /// In en, this message translates to:
  /// **'Find twonly, choose a size, then tap Add Widget.'**
  String get contactGroupWidgetTutorialIosStep2;

  /// No description provided for @contactGroupWidgetTutorialIosStep3.
  ///
  /// In en, this message translates to:
  /// **'Touch and hold the widget, tap Edit Widget, then select this contact group.'**
  String get contactGroupWidgetTutorialIosStep3;

  /// No description provided for @contactGroupUsedByWidgetSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{A widget on your home screen shows photos from this group.} other{{count} widgets on your home screen show photos from this group.}}'**
  String contactGroupUsedByWidgetSubtitle(int count);

  /// No description provided for @contactGroupDeleteBlockedByWidget.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This contact group is used by a widget on your home screen. Remove that widget first, then you can delete the group.} other{This contact group is used by {count} widgets on your home screen. Remove those widgets first, then you can delete the group.}}'**
  String contactGroupDeleteBlockedByWidget(int count);

  /// No description provided for @webxdcStoreMenu.
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get webxdcStoreMenu;

  /// No description provided for @webxdcStoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Add an app'**
  String get webxdcStoreTitle;

  /// No description provided for @webxdcStoreEmpty.
  ///
  /// In en, this message translates to:
  /// **'No apps are available yet.'**
  String get webxdcStoreEmpty;

  /// No description provided for @webxdcStoreOffline.
  ///
  /// In en, this message translates to:
  /// **'The app list could not be loaded. Check your connection and try again.'**
  String get webxdcStoreOffline;

  /// No description provided for @webxdcStoreFailed.
  ///
  /// In en, this message translates to:
  /// **'The app could not be added to this chat.'**
  String get webxdcStoreFailed;

  /// No description provided for @webxdcStoreDirectChatHint.
  ///
  /// In en, this message translates to:
  /// **'Some games can only be played in direct chats.'**
  String get webxdcStoreDirectChatHint;

  /// No description provided for @webxdcStoreAlreadyAdded.
  ///
  /// In en, this message translates to:
  /// **'Already added to this chat'**
  String get webxdcStoreAlreadyAdded;

  /// No description provided for @webxdcChatApps.
  ///
  /// In en, this message translates to:
  /// **'Chat apps'**
  String get webxdcChatApps;

  /// No description provided for @webxdcChatAppsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No one-time apps have been added to this chat yet.'**
  String get webxdcChatAppsEmpty;

  /// No description provided for @webxdcUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This app could not be loaded.'**
  String get webxdcUnavailable;

  /// Screen reader label of a chat member who has the same webxdc app open right now
  ///
  /// In en, this message translates to:
  /// **'{name} is here too'**
  String webxdcMemberIsHere(String name);

  /// No description provided for @webxdcDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Everything this app saved on this device is deleted. Other members keep their own copy.'**
  String get webxdcDeleteConfirm;

  /// No description provided for @webxdcExternalLinkTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave twonly?'**
  String get webxdcExternalLinkTitle;

  /// No description provided for @webxdcExternalLinkBody.
  ///
  /// In en, this message translates to:
  /// **'This link opens outside twonly, in your browser:'**
  String get webxdcExternalLinkBody;

  /// No description provided for @notificationStory.
  ///
  /// In en, this message translates to:
  /// **'posted a story.'**
  String get notificationStory;

  /// No description provided for @settingsNotifyStories.
  ///
  /// In en, this message translates to:
  /// **'Story notifications'**
  String get settingsNotifyStories;

  /// No description provided for @settingsNotifyStoriesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Be notified of the first story of the day from contacts you\'ve written with in the last two weeks.'**
  String get settingsNotifyStoriesSubtitle;

  /// No description provided for @settingsNotifyEnabled.
  ///
  /// In en, this message translates to:
  /// **'Show notifications'**
  String get settingsNotifyEnabled;

  /// No description provided for @settingsNotifyReactions.
  ///
  /// In en, this message translates to:
  /// **'Reaction notifications'**
  String get settingsNotifyReactions;

  /// No description provided for @settingsNotifyReactionsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Be notified when someone reacts to your messages or stories.'**
  String get settingsNotifyReactionsSubtitle;

  /// No description provided for @settingsNotifySounds.
  ///
  /// In en, this message translates to:
  /// **'Sounds'**
  String get settingsNotifySounds;

  /// No description provided for @settingsNotifySoundsChange.
  ///
  /// In en, this message translates to:
  /// **'Change sound and vibration'**
  String get settingsNotifySoundsChange;

  /// No description provided for @settingsNotifySoundsChangeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Opens your phone’s notification settings.'**
  String get settingsNotifySoundsChangeSubtitle;

  /// No description provided for @settingsNotifyTroubleshooting.
  ///
  /// In en, this message translates to:
  /// **'Troubleshooting'**
  String get settingsNotifyTroubleshooting;

  /// No description provided for @contactGroupShareStories.
  ///
  /// In en, this message translates to:
  /// **'Share stories'**
  String get contactGroupShareStories;

  /// No description provided for @contactGroupShareStoriesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Offer this group as an audience when you post a story.'**
  String get contactGroupShareStoriesSubtitle;

  /// No description provided for @contactGroupStoriesFeature.
  ///
  /// In en, this message translates to:
  /// **'Stories'**
  String get contactGroupStoriesFeature;

  /// No description provided for @story.
  ///
  /// In en, this message translates to:
  /// **'Story'**
  String get story;

  /// No description provided for @storyExpired.
  ///
  /// In en, this message translates to:
  /// **'Story expired'**
  String get storyExpired;

  /// No description provided for @storyMine.
  ///
  /// In en, this message translates to:
  /// **'My story'**
  String get storyMine;

  /// No description provided for @storyDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete story?'**
  String get storyDeleteTitle;

  /// No description provided for @storyDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'This removes it from your story.'**
  String get storyDeleteBody;

  /// No description provided for @storyDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get storyDelete;

  /// No description provided for @storyDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete it. Try again in a moment.'**
  String get storyDeleteFailed;

  /// No description provided for @storyShowAgain.
  ///
  /// In en, this message translates to:
  /// **'Show again'**
  String get storyShowAgain;

  /// No description provided for @shareImageStory.
  ///
  /// In en, this message translates to:
  /// **'Story'**
  String get shareImageStory;

  /// No description provided for @shareImageStoryAudience.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Reaches 1 contact} other{Reaches {count} contacts}}'**
  String shareImageStoryAudience(int count);

  /// No description provided for @shareImageStoryUnavailable.
  ///
  /// In en, this message translates to:
  /// **'twonly-protected media can\'t be posted as a story.'**
  String get shareImageStoryUnavailable;

  /// No description provided for @shareImageStoryAll.
  ///
  /// In en, this message translates to:
  /// **'All contacts'**
  String get shareImageStoryAll;

  /// No description provided for @shareImageStoryNewGroup.
  ///
  /// In en, this message translates to:
  /// **'New story group'**
  String get shareImageStoryNewGroup;

  /// No description provided for @shareImageStoryFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not post the story. One send can reach at most {max} people.'**
  String shareImageStoryFailed(int max);

  /// No description provided for @notificationStoryReply.
  ///
  /// In en, this message translates to:
  /// **'has replied to your story.'**
  String get notificationStoryReply;

  /// No description provided for @notificationStoryReaction.
  ///
  /// In en, this message translates to:
  /// **'has reacted with {reaction} to your story.'**
  String notificationStoryReaction(Object reaction);

  /// No description provided for @notificationStoredStory.
  ///
  /// In en, this message translates to:
  /// **'has saved your story.'**
  String get notificationStoredStory;

  /// No description provided for @storyViews.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No views yet} =1{1 view} other{{count} views}}'**
  String storyViews(int count);

  /// No description provided for @storyStatusUploading.
  ///
  /// In en, this message translates to:
  /// **'Uploading'**
  String get storyStatusUploading;

  /// No description provided for @storyStatusUploadLimit.
  ///
  /// In en, this message translates to:
  /// **'Upload limit reached'**
  String get storyStatusUploadLimit;

  /// No description provided for @storyStatusStorageFull.
  ///
  /// In en, this message translates to:
  /// **'Upload storage full'**
  String get storyStatusStorageFull;

  /// No description provided for @storyStatusFileLimit.
  ///
  /// In en, this message translates to:
  /// **'File too large'**
  String get storyStatusFileLimit;

  /// No description provided for @storyStatusSent.
  ///
  /// In en, this message translates to:
  /// **'Sent, not received yet'**
  String get storyStatusSent;

  /// No description provided for @storyStatusReceived.
  ///
  /// In en, this message translates to:
  /// **'Received by {received} of {count}'**
  String storyStatusReceived(int received, int count);

  /// No description provided for @sticker.
  ///
  /// In en, this message translates to:
  /// **'Sticker'**
  String get sticker;

  /// No description provided for @stickers.
  ///
  /// In en, this message translates to:
  /// **'Stickers'**
  String get stickers;

  /// No description provided for @createSticker.
  ///
  /// In en, this message translates to:
  /// **'Create sticker'**
  String get createSticker;

  /// No description provided for @stickerPickFromGallery.
  ///
  /// In en, this message translates to:
  /// **'Pick from gallery'**
  String get stickerPickFromGallery;

  /// No description provided for @stickerAdded.
  ///
  /// In en, this message translates to:
  /// **'Sticker saved'**
  String get stickerAdded;

  /// No description provided for @stickerCreateFailed.
  ///
  /// In en, this message translates to:
  /// **'The sticker could not be created.'**
  String get stickerCreateFailed;

  /// No description provided for @stickerSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'The sticker could not be saved.'**
  String get stickerSaveFailed;

  /// No description provided for @notificationSticker.
  ///
  /// In en, this message translates to:
  /// **'sent a sticker{inGroup}.'**
  String notificationSticker(Object inGroup);

  /// No description provided for @storeSticker.
  ///
  /// In en, this message translates to:
  /// **'Save sticker'**
  String get storeSticker;

  /// No description provided for @removeSticker.
  ///
  /// In en, this message translates to:
  /// **'Remove from collection'**
  String get removeSticker;

  /// No description provided for @deleteSticker.
  ///
  /// In en, this message translates to:
  /// **'Delete sticker'**
  String get deleteSticker;

  /// No description provided for @rotateSticker.
  ///
  /// In en, this message translates to:
  /// **'Rotate sticker'**
  String get rotateSticker;

  /// No description provided for @stickerRotateFailed.
  ///
  /// In en, this message translates to:
  /// **'The sticker could not be rotated.'**
  String get stickerRotateFailed;

  /// No description provided for @stickerDraftRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get stickerDraftRotate;

  /// No description provided for @stickerDraftErase.
  ///
  /// In en, this message translates to:
  /// **'Erase'**
  String get stickerDraftErase;

  /// No description provided for @stickerEraseTitle.
  ///
  /// In en, this message translates to:
  /// **'Erase parts'**
  String get stickerEraseTitle;

  /// No description provided for @stickerEraseHint.
  ///
  /// In en, this message translates to:
  /// **'Paint over everything you want to remove.'**
  String get stickerEraseHint;

  /// No description provided for @stickerEraseBrushSize.
  ///
  /// In en, this message translates to:
  /// **'Brush size'**
  String get stickerEraseBrushSize;

  /// No description provided for @stickerEraseApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get stickerEraseApply;

  /// No description provided for @stickerEraseFailed.
  ///
  /// In en, this message translates to:
  /// **'The changes could not be applied. Make sure part of the image is left.'**
  String get stickerEraseFailed;

  /// No description provided for @releaseNotesTitle.
  ///
  /// In en, this message translates to:
  /// **'What\'s new'**
  String get releaseNotesTitle;

  /// No description provided for @releaseNotesIntroduction.
  ///
  /// In en, this message translates to:
  /// **'The biggest twonly update yet is here. Here\'s a quick look at what\'s new.'**
  String get releaseNotesIntroduction;

  /// No description provided for @releaseNotesAlsoImproved.
  ///
  /// In en, this message translates to:
  /// **'Also improved'**
  String get releaseNotesAlsoImproved;

  /// No description provided for @releaseNotesStickers.
  ///
  /// In en, this message translates to:
  /// **'Stickers'**
  String get releaseNotesStickers;

  /// No description provided for @releaseNotesStickersDescription.
  ///
  /// In en, this message translates to:
  /// **'Turn your photos into stickers and share them in chats.'**
  String get releaseNotesStickersDescription;

  /// No description provided for @releaseNotesWidgets.
  ///
  /// In en, this message translates to:
  /// **'Widgets'**
  String get releaseNotesWidgets;

  /// No description provided for @releaseNotesWidgetsDescription.
  ///
  /// In en, this message translates to:
  /// **'See fresh photos from your favorite people right on your home screen.'**
  String get releaseNotesWidgetsDescription;

  /// No description provided for @releaseNotesStories.
  ///
  /// In en, this message translates to:
  /// **'Stories'**
  String get releaseNotesStories;

  /// No description provided for @releaseNotesStoriesDescription.
  ///
  /// In en, this message translates to:
  /// **'Share moments with your contacts for 24 hours.'**
  String get releaseNotesStoriesDescription;

  /// No description provided for @releaseNotesMiniGames.
  ///
  /// In en, this message translates to:
  /// **'Mini games in chats & groups'**
  String get releaseNotesMiniGames;

  /// No description provided for @releaseNotesMiniGamesDescription.
  ///
  /// In en, this message translates to:
  /// **'Play small games together, right inside your conversations.'**
  String get releaseNotesMiniGamesDescription;

  /// No description provided for @releaseNotesMemoriesMap.
  ///
  /// In en, this message translates to:
  /// **'Memories on the map'**
  String get releaseNotesMemoriesMap;

  /// No description provided for @releaseNotesMemoriesMapDescription.
  ///
  /// In en, this message translates to:
  /// **'Save locations with your photos and videos in Memories and explore them on a map. Enable this in Settings > Memories & Storage.'**
  String get releaseNotesMemoriesMapDescription;

  /// No description provided for @releaseNotesReliableMessages.
  ///
  /// In en, this message translates to:
  /// **'Better message and push reliability'**
  String get releaseNotesReliableMessages;

  /// No description provided for @releaseNotesImprovedUi.
  ///
  /// In en, this message translates to:
  /// **'Improved interface'**
  String get releaseNotesImprovedUi;

  /// No description provided for @releaseNotesCustomAvatars.
  ///
  /// In en, this message translates to:
  /// **'Custom avatars'**
  String get releaseNotesCustomAvatars;

  /// No description provided for @releaseNotesArabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic language (experimental)'**
  String get releaseNotesArabic;

  /// No description provided for @memoriesMapTitle.
  ///
  /// In en, this message translates to:
  /// **'Memories map'**
  String get memoriesMapTitle;

  /// No description provided for @memoriesMapNoLocations.
  ///
  /// In en, this message translates to:
  /// **'No saved memories have a recorded location yet.'**
  String get memoriesMapNoLocations;

  /// No description provided for @memoriesMapNoResults.
  ///
  /// In en, this message translates to:
  /// **'No memories in this area. Move or zoom the map to explore another place.'**
  String get memoriesMapNoResults;

  /// No description provided for @memoriesMapLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load the map. Check your connection and try again.'**
  String get memoriesMapLoadError;

  /// No description provided for @memoriesMapVisibleCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1 {1 memory in this area} other {{count} memories in this area}}'**
  String memoriesMapVisibleCount(int count);

  /// No description provided for @mediaSendFailed.
  ///
  /// In en, this message translates to:
  /// **'Send failed'**
  String get mediaSendFailed;

  /// No description provided for @messageSendFailedUserInactive.
  ///
  /// In en, this message translates to:
  /// **'User inactive'**
  String get messageSendFailedUserInactive;

  /// No description provided for @userUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This user is currently unavailable'**
  String get userUnavailable;

  /// No description provided for @messageSendDeferred.
  ///
  /// In en, this message translates to:
  /// **'Sending later'**
  String get messageSendDeferred;

  /// No description provided for @messageSendDeferredExplanation.
  ///
  /// In en, this message translates to:
  /// **'The server is holding this message back for now, usually because the recipient hasn\'t fetched your earlier messages yet. twonly sends it automatically later.'**
  String get messageSendDeferredExplanation;

  /// No description provided for @mailboxSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'Synchronizing twonly'**
  String get mailboxSyncTitle;

  /// No description provided for @mailboxSyncBody.
  ///
  /// In en, this message translates to:
  /// **'twonly is synchronizing this device and downloading your messages. Please keep the app open until it is done.'**
  String get mailboxSyncBody;

  /// No description provided for @mailboxSyncRemaining.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 message left} other{{count} messages left}}'**
  String mailboxSyncRemaining(int count);

  /// No description provided for @notificationGameTurn.
  ///
  /// In en, this message translates to:
  /// **'has played {gameName}. It is your turn.'**
  String notificationGameTurn(String gameName);

  /// No description provided for @notificationGameWon.
  ///
  /// In en, this message translates to:
  /// **'has played {gameName}. You have won.'**
  String notificationGameWon(String gameName);

  /// No description provided for @notificationGameLost.
  ///
  /// In en, this message translates to:
  /// **'has played {gameName}. You have lost.'**
  String notificationGameLost(String gameName);

  /// No description provided for @notificationGameFallbackName.
  ///
  /// In en, this message translates to:
  /// **'a game'**
  String get notificationGameFallbackName;

  /// No description provided for @chatGameTurn.
  ///
  /// In en, this message translates to:
  /// **'It is your turn.'**
  String get chatGameTurn;

  /// No description provided for @chatGameWon.
  ///
  /// In en, this message translates to:
  /// **'You have won.'**
  String get chatGameWon;

  /// No description provided for @chatGameLost.
  ///
  /// In en, this message translates to:
  /// **'You have lost.'**
  String get chatGameLost;

  /// No description provided for @chatGamePlayed.
  ///
  /// In en, this message translates to:
  /// **'You have played.'**
  String get chatGamePlayed;

  /// No description provided for @chatGameOtherPlayed.
  ///
  /// In en, this message translates to:
  /// **'Played.'**
  String get chatGameOtherPlayed;

  /// No description provided for @chatGameDraw.
  ///
  /// In en, this message translates to:
  /// **'It is a draw.'**
  String get chatGameDraw;

  /// No description provided for @storeReviewPromptTitle.
  ///
  /// In en, this message translates to:
  /// **'Thank you for testing twonly'**
  String get storeReviewPromptTitle;

  /// No description provided for @storeReviewPromptDesc.
  ///
  /// In en, this message translates to:
  /// **'If you want to help twonly, please leave a review on the {store}.'**
  String storeReviewPromptDesc(String store);

  /// No description provided for @storeReviewPromptReview.
  ///
  /// In en, this message translates to:
  /// **'Write a review'**
  String get storeReviewPromptReview;

  /// No description provided for @storeReviewPromptHide.
  ///
  /// In en, this message translates to:
  /// **'Don\'t show again'**
  String get storeReviewPromptHide;

  /// No description provided for @memoriesBackupReminderTitle.
  ///
  /// In en, this message translates to:
  /// **'Protect your memories'**
  String get memoriesBackupReminderTitle;

  /// No description provided for @memoriesBackupReminderDesc.
  ///
  /// In en, this message translates to:
  /// **'Your plan includes the Memories Backup. Turn it on so your memories stay safe, even if you lose your phone. All end-to-end encrypted.'**
  String get memoriesBackupReminderDesc;

  /// No description provided for @memoriesBackupReminderEnable.
  ///
  /// In en, this message translates to:
  /// **'Turn on backup'**
  String get memoriesBackupReminderEnable;

  /// No description provided for @memoriesBackupReminderSeePlans.
  ///
  /// In en, this message translates to:
  /// **'See plans'**
  String get memoriesBackupReminderSeePlans;

  /// No description provided for @memoriesBackupReminderHide.
  ///
  /// In en, this message translates to:
  /// **'Don\'t show again'**
  String get memoriesBackupReminderHide;

  /// No description provided for @settingsProfileSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Edit profile · QR code'**
  String get settingsProfileSubtitle;

  /// No description provided for @settingsChatsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Reactions, stories, camera & sending'**
  String get settingsChatsSubtitle;

  /// No description provided for @settingsNotificationsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Reactions, stories, sounds & problems'**
  String get settingsNotificationsSubtitle;

  /// No description provided for @settingsAppearanceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Light / dark mode, colors & app language'**
  String get settingsAppearanceSubtitle;

  /// No description provided for @settingsPrivacySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Profile visibility, friends & app lock'**
  String get settingsPrivacySubtitle;

  /// No description provided for @settingsBackupSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Account access, messages & Memories'**
  String get settingsBackupSubtitle;

  /// No description provided for @settingsStorageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Free up space & save media'**
  String get settingsStorageSubtitle;

  /// No description provided for @settingsRecoveryMissing.
  ///
  /// In en, this message translates to:
  /// **'No account recovery set up'**
  String get settingsRecoveryMissing;

  /// No description provided for @settingsNotificationsDisabled.
  ///
  /// In en, this message translates to:
  /// **'Notifications are off in system settings'**
  String get settingsNotificationsDisabled;

  /// No description provided for @settingsNotificationsEnabled.
  ///
  /// In en, this message translates to:
  /// **'Notifications allowed'**
  String get settingsNotificationsEnabled;

  /// No description provided for @settingsNotificationsDisabledHelp.
  ///
  /// In en, this message translates to:
  /// **'Allow notifications in your phone’s settings first. Tap the status above to open them.'**
  String get settingsNotificationsDisabledHelp;

  /// No description provided for @settingsStatusLoading.
  ///
  /// In en, this message translates to:
  /// **'Checking status…'**
  String get settingsStatusLoading;

  /// No description provided for @settingsStatusUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Status could not be loaded'**
  String get settingsStatusUnavailable;

  /// No description provided for @settingsNewsShortcut.
  ///
  /// In en, this message translates to:
  /// **'Always hide news icon'**
  String get settingsNewsShortcut;

  /// No description provided for @settingsDownloadNone.
  ///
  /// In en, this message translates to:
  /// **'No automatic photo or video downloads'**
  String get settingsDownloadNone;

  /// No description provided for @settingsDeleteAccountFailed.
  ///
  /// In en, this message translates to:
  /// **'Your account could not be deleted. Check your internet connection and try again.'**
  String get settingsDeleteAccountFailed;

  /// No description provided for @settingsAccountDeleted.
  ///
  /// In en, this message translates to:
  /// **'Account deleted'**
  String get settingsAccountDeleted;

  /// No description provided for @settingsOpenAppAgain.
  ///
  /// In en, this message translates to:
  /// **'Tap to open the app again'**
  String get settingsOpenAppAgain;

  /// No description provided for @settingsBackupNever.
  ///
  /// In en, this message translates to:
  /// **'Not backed up yet'**
  String get settingsBackupNever;

  /// No description provided for @settingsBackupPending.
  ///
  /// In en, this message translates to:
  /// **'Backup pending'**
  String get settingsBackupPending;

  /// No description provided for @settingsBackupFailed.
  ///
  /// In en, this message translates to:
  /// **'Last backup failed'**
  String get settingsBackupFailed;

  /// No description provided for @settingsBackupSaved.
  ///
  /// In en, this message translates to:
  /// **'Last successful backup'**
  String get settingsBackupSaved;

  /// No description provided for @settingsPasswordConfigured.
  ///
  /// In en, this message translates to:
  /// **'Password set up · Manage'**
  String get settingsPasswordConfigured;

  /// No description provided for @settingsMemoriesBackupActive.
  ///
  /// In en, this message translates to:
  /// **'Backup enabled'**
  String get settingsMemoriesBackupActive;

  /// No description provided for @settingsMemoriesBackupActiveUsage.
  ///
  /// In en, this message translates to:
  /// **'Backup enabled · {used} of {max} used'**
  String settingsMemoriesBackupActiveUsage(String used, String max);

  /// No description provided for @settingsMemoriesBackupInactive.
  ///
  /// In en, this message translates to:
  /// **'Not enabled · Tap to enable'**
  String get settingsMemoriesBackupInactive;

  /// No description provided for @settingsRecoveryFriendsLoading.
  ///
  /// In en, this message translates to:
  /// **'Checking your trusted friends…'**
  String get settingsRecoveryFriendsLoading;

  /// No description provided for @settingsRecoveryFriendsReady.
  ///
  /// In en, this message translates to:
  /// **'Enough active friends · {count} active (at least {required} needed)'**
  String settingsRecoveryFriendsReady(int count, int required);

  /// No description provided for @settingsRecoveryFriendsWaiting.
  ///
  /// In en, this message translates to:
  /// **'Not enough active friends yet · {count} of {required} required'**
  String settingsRecoveryFriendsWaiting(int count, int required);

  /// No description provided for @settingsArchiveNeedsPassword.
  ///
  /// In en, this message translates to:
  /// **'Set up a recovery password above to back up contacts and messages.'**
  String get settingsArchiveNeedsPassword;

  /// No description provided for @settingsChangelog.
  ///
  /// In en, this message translates to:
  /// **'Changelog'**
  String get settingsChangelog;

  /// No description provided for @settingsOnVacationTitle.
  ///
  /// In en, this message translates to:
  /// **'On Vacation'**
  String get settingsOnVacationTitle;

  /// No description provided for @settingsOnVacationSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Freeze your flames while you are away'**
  String get settingsOnVacationSubtitle;

  /// No description provided for @settingsImportFlamesTitle.
  ///
  /// In en, this message translates to:
  /// **'Import Your Flames'**
  String get settingsImportFlamesTitle;

  /// No description provided for @settingsImportFlamesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Import your flame counter from Snapchat'**
  String get settingsImportFlamesSubtitle;

  /// No description provided for @importFlamesExplanation.
  ///
  /// In en, this message translates to:
  /// **'Moving over from Snapchat? Bring your streak with you. You can set it once per friend, within {days} days after adding them on twonly. Your friend sees the same number.'**
  String importFlamesExplanation(int days);

  /// No description provided for @importFlamesEmpty.
  ///
  /// In en, this message translates to:
  /// **'You have no friends on twonly yet.'**
  String get importFlamesEmpty;

  /// No description provided for @importFlamesSectionAvailable.
  ///
  /// In en, this message translates to:
  /// **'Ready to import'**
  String get importFlamesSectionAvailable;

  /// No description provided for @importFlamesSectionUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No longer possible'**
  String get importFlamesSectionUnavailable;

  /// No description provided for @importFlamesDaysLeft.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Possible for 1 more day} other{Possible for {count} more days}}'**
  String importFlamesDaysLeft(int count);

  /// No description provided for @importFlamesAlreadyImported.
  ///
  /// In en, this message translates to:
  /// **'Already imported'**
  String get importFlamesAlreadyImported;

  /// No description provided for @importFlamesTooOld.
  ///
  /// In en, this message translates to:
  /// **'Added more than {days} days ago'**
  String importFlamesTooOld(int days);

  /// No description provided for @importFlamesDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Flames with {name}'**
  String importFlamesDialogTitle(String name);

  /// No description provided for @importFlamesDialogBody.
  ///
  /// In en, this message translates to:
  /// **'Enter your current Snapchat streak with {name}. You can only do this once, and {name} will see the same number.'**
  String importFlamesDialogBody(String name);

  /// No description provided for @importFlamesFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Streak in days'**
  String get importFlamesFieldLabel;

  /// No description provided for @importFlamesInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a number from 1 to {max}.'**
  String importFlamesInvalid(int max);

  /// No description provided for @importFlamesConfirm.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get importFlamesConfirm;

  /// No description provided for @importFlamesSuccess.
  ///
  /// In en, this message translates to:
  /// **'Your streak with {name} is now {count} days.'**
  String importFlamesSuccess(String name, int count);

  /// No description provided for @importFlamesRefused.
  ///
  /// In en, this message translates to:
  /// **'This streak could not be imported. It has to be larger than your current twonly streak.'**
  String get importFlamesRefused;

  /// No description provided for @importFlamesFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not import the flames. Please try again.'**
  String get importFlamesFailed;

  /// No description provided for @onVacationActiveUntil.
  ///
  /// In en, this message translates to:
  /// **'On vacation until {date}'**
  String onVacationActiveUntil(Object date);

  /// No description provided for @onVacationExplanation.
  ///
  /// In en, this message translates to:
  /// **'While you are on vacation, your flames are frozen: they cannot be lost, but they do not grow either. Everyone you have more than {count} flames with gets a message and sees your vacation icon instead of the flame.'**
  String onVacationExplanation(Object count);

  /// No description provided for @onVacationIcon.
  ///
  /// In en, this message translates to:
  /// **'Icon'**
  String get onVacationIcon;

  /// No description provided for @onVacationDuration.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get onVacationDuration;

  /// No description provided for @onVacationDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String onVacationDays(num count);

  /// No description provided for @onVacationCountsAgain.
  ///
  /// In en, this message translates to:
  /// **'Your flames count again from {date}.'**
  String onVacationCountsAgain(Object date);

  /// No description provided for @onVacationAffectedChats.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No chat has more than {min} flames yet.} =1{1 chat will be frozen.} other{{count} chats will be frozen.}}'**
  String onVacationAffectedChats(num count, Object min);

  /// No description provided for @onVacationNothingToFreeze.
  ///
  /// In en, this message translates to:
  /// **'None of your chats has more than {count} flames, so there is nothing to freeze.'**
  String onVacationNothingToFreeze(Object count);

  /// No description provided for @onVacationStart.
  ///
  /// In en, this message translates to:
  /// **'Go on vacation'**
  String get onVacationStart;

  /// No description provided for @onVacationStarted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Enjoy your vacation! 1 chat is frozen.} other{Enjoy your vacation! {count} chats are frozen.}}'**
  String onVacationStarted(num count);

  /// No description provided for @onVacationEnd.
  ///
  /// In en, this message translates to:
  /// **'End vacation'**
  String get onVacationEnd;

  /// No description provided for @onVacationEndConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'End your vacation?'**
  String get onVacationEndConfirmTitle;

  /// No description provided for @onVacationEndConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Your flames count again from today, and your friends will be told.'**
  String get onVacationEndConfirmBody;

  /// No description provided for @onVacationFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not start your vacation. Please try again.'**
  String get onVacationFailed;

  /// No description provided for @chatEntryVacationStarted.
  ///
  /// In en, this message translates to:
  /// **'On vacation until {date}. The flames are frozen until then.'**
  String chatEntryVacationStarted(Object date);

  /// No description provided for @chatEntryVacationEnded.
  ///
  /// In en, this message translates to:
  /// **'Back from vacation. The flames count again.'**
  String get chatEntryVacationEnded;

  /// No description provided for @notificationVacation.
  ///
  /// In en, this message translates to:
  /// **'is on vacation. Your flames are frozen.'**
  String get notificationVacation;

  /// No description provided for @notificationVacationEnd.
  ///
  /// In en, this message translates to:
  /// **'is back from vacation.'**
  String get notificationVacationEnd;

  /// No description provided for @settingsChatsSectionChats.
  ///
  /// In en, this message translates to:
  /// **'Chats'**
  String get settingsChatsSectionChats;

  /// No description provided for @settingsChatsSectionFlames.
  ///
  /// In en, this message translates to:
  /// **'Flames'**
  String get settingsChatsSectionFlames;

  /// No description provided for @settingsChatsSectionCamera.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get settingsChatsSectionCamera;

  /// No description provided for @memoryImporterConnectTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect importer'**
  String get memoryImporterConnectTitle;

  /// No description provided for @memoryImporterConnectBody.
  ///
  /// In en, this message translates to:
  /// **'This browser session can only add new memories to your account. It can never access your existing uploads.'**
  String get memoryImporterConnectBody;

  /// No description provided for @memoryImporterConnectWarning.
  ///
  /// In en, this message translates to:
  /// **'Only connect if you opened {origin} yourself. twonly never asks you to scan a code for support, a reward or a verification.'**
  String memoryImporterConnectWarning(String origin);

  /// No description provided for @memoryImporterConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get memoryImporterConnect;

  /// No description provided for @memoryImporterConnectIn.
  ///
  /// In en, this message translates to:
  /// **'Connect ({seconds})'**
  String memoryImporterConnectIn(int seconds);

  /// No description provided for @memoryImporterConnectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get memoryImporterConnectedTitle;

  /// No description provided for @memoryImporterConnected.
  ///
  /// In en, this message translates to:
  /// **'Continue on your computer: check that it shows your username, then start the upload. Your memories appear here while they upload.'**
  String get memoryImporterConnected;

  /// No description provided for @memoryImporterConnectedDone.
  ///
  /// In en, this message translates to:
  /// **'Got it, continue on my computer'**
  String get memoryImporterConnectedDone;

  /// No description provided for @memoryImporterAlreadyClaimed.
  ///
  /// In en, this message translates to:
  /// **'Someone else already scanned this code. Reload the import page, do not show the code to anyone, and scan again.'**
  String get memoryImporterAlreadyClaimed;

  /// No description provided for @memoryImporterCodeExpired.
  ///
  /// In en, this message translates to:
  /// **'This code has expired. Reload the import page and scan the new code.'**
  String get memoryImporterCodeExpired;

  /// No description provided for @memoryImporterTooMany.
  ///
  /// In en, this message translates to:
  /// **'Three importers are already connected. Remove one in Settings → Memories → Import from other apps.'**
  String get memoryImporterTooMany;

  /// No description provided for @memoryImporterNeedsPlan.
  ///
  /// In en, this message translates to:
  /// **'Importing memories needs a plan with memories storage.'**
  String get memoryImporterNeedsPlan;

  /// No description provided for @memoryImporterRequiresPlanTitle.
  ///
  /// In en, this message translates to:
  /// **'Requires a subscription'**
  String get memoryImporterRequiresPlanTitle;

  /// No description provided for @memoryImporterRequiresPlan.
  ///
  /// In en, this message translates to:
  /// **'Imported memories are stored in your Memories Backup, which is part of the paid plans. Upgrade to connect an importer.'**
  String get memoryImporterRequiresPlan;

  /// No description provided for @memoryImporterUpgrade.
  ///
  /// In en, this message translates to:
  /// **'Upgrade plan'**
  String get memoryImporterUpgrade;

  /// No description provided for @memoryImporterRequiresBackupTitle.
  ///
  /// In en, this message translates to:
  /// **'Turn on Memories Backup'**
  String get memoryImporterRequiresBackupTitle;

  /// No description provided for @memoryImporterRequiresBackup.
  ///
  /// In en, this message translates to:
  /// **'Imported memories are stored in your Memories Backup. Turn it on to connect an importer.'**
  String get memoryImporterRequiresBackup;

  /// No description provided for @memoryImporterEnableBackup.
  ///
  /// In en, this message translates to:
  /// **'Turn on Memories Backup'**
  String get memoryImporterEnableBackup;

  /// No description provided for @memoryImporterConnectFailed.
  ///
  /// In en, this message translates to:
  /// **'The importer could not be connected. Check your connection and try again.'**
  String get memoryImporterConnectFailed;

  /// No description provided for @memoryImporterScanOnlyTitle.
  ///
  /// In en, this message translates to:
  /// **'Use the twonly camera'**
  String get memoryImporterScanOnlyTitle;

  /// No description provided for @memoryImporterScanOnly.
  ///
  /// In en, this message translates to:
  /// **'A memories importer can only be connected by scanning its code with the twonly camera. Open twonly, then scan the code shown on your computer. Never connect a code someone sent you.'**
  String get memoryImporterScanOnly;

  /// No description provided for @memoryImporterHowTo.
  ///
  /// In en, this message translates to:
  /// **'Import memories from Snapchat and other apps: open {origin} on your computer and scan the code shown there with the twonly camera.'**
  String memoryImporterHowTo(String origin);

  /// No description provided for @memoryImporterTitle.
  ///
  /// In en, this message translates to:
  /// **'Import memories'**
  String get memoryImporterTitle;

  /// No description provided for @memoryImporterFromOtherApps.
  ///
  /// In en, this message translates to:
  /// **'Import from other apps'**
  String get memoryImporterFromOtherApps;

  /// No description provided for @memoryImporterOpenPage.
  ///
  /// In en, this message translates to:
  /// **'Open {origin}'**
  String memoryImporterOpenPage(String origin);

  /// No description provided for @memoryImporterNothingYet.
  ///
  /// In en, this message translates to:
  /// **'Nothing uploaded yet'**
  String get memoryImporterNothingYet;

  /// No description provided for @memoryImporterActionFailed.
  ///
  /// In en, this message translates to:
  /// **'That did not work. Check your connection and try again.'**
  String get memoryImporterActionFailed;

  /// No description provided for @memoryImporterSectionConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected importers'**
  String get memoryImporterSectionConnected;

  /// No description provided for @memoryImporterSectionPast.
  ///
  /// In en, this message translates to:
  /// **'Completed imports'**
  String get memoryImporterSectionPast;

  /// No description provided for @memoryImporterUploaded.
  ///
  /// In en, this message translates to:
  /// **'{count} memories, {size}'**
  String memoryImporterUploaded(int count, String size);

  /// No description provided for @memoryImporterActiveUntil.
  ///
  /// In en, this message translates to:
  /// **'Connected until {date}'**
  String memoryImporterActiveUntil(String date);

  /// No description provided for @memoryImporterRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get memoryImporterRemove;

  /// No description provided for @memoryImporterRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove this importer?'**
  String get memoryImporterRemoveTitle;

  /// No description provided for @memoryImporterRemoveBody.
  ///
  /// In en, this message translates to:
  /// **'The computer can no longer upload. Upload permissions it already received stay valid for up to 5 minutes.'**
  String get memoryImporterRemoveBody;

  /// No description provided for @memoryImporterRemoveKeep.
  ///
  /// In en, this message translates to:
  /// **'Remove and keep its memories'**
  String get memoryImporterRemoveKeep;

  /// No description provided for @memoryImporterRemoveDelete.
  ///
  /// In en, this message translates to:
  /// **'Remove and delete everything it uploaded'**
  String get memoryImporterRemoveDelete;

  /// No description provided for @memoryImporterPastSummary.
  ///
  /// In en, this message translates to:
  /// **'{count} memories · {range}'**
  String memoryImporterPastSummary(int count, String range);

  /// No description provided for @memoryImporterDeleteImport.
  ///
  /// In en, this message translates to:
  /// **'Delete everything from this import'**
  String get memoryImporterDeleteImport;

  /// No description provided for @memoryImporterDeleteImportConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} memories from this import from all your devices and the cloud? This cannot be undone.'**
  String memoryImporterDeleteImportConfirm(int count);

  /// No description provided for @memoryImporterUnreadable.
  ///
  /// In en, this message translates to:
  /// **'{count} imported items could not be read'**
  String memoryImporterUnreadable(int count);

  /// No description provided for @memoryImporterUnreadableBody.
  ///
  /// In en, this message translates to:
  /// **'They were not added to your gallery but still use storage. Delete them to free the space.'**
  String get memoryImporterUnreadableBody;

  /// No description provided for @memoryImporterDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get memoryImporterDelete;

  /// No description provided for @memoryImportProgressTitle.
  ///
  /// In en, this message translates to:
  /// **'Importing memories'**
  String get memoryImportProgressTitle;

  /// No description provided for @memoryImportProgressCount.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String memoryImportProgressCount(int done, int total);

  /// No description provided for @memoryImportProgressAdded.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 added} other{{count} added}}'**
  String memoryImportProgressAdded(int count);

  /// No description provided for @storyAdd.
  ///
  /// In en, this message translates to:
  /// **'Story'**
  String get storyAdd;

  /// No description provided for @storyPost.
  ///
  /// In en, this message translates to:
  /// **'Post story'**
  String get storyPost;

  /// No description provided for @storyAvailableFor.
  ///
  /// In en, this message translates to:
  /// **'Available for'**
  String get storyAvailableFor;

  /// No description provided for @story24Hours.
  ///
  /// In en, this message translates to:
  /// **'24 hours'**
  String get story24Hours;

  /// No description provided for @storyDays.
  ///
  /// In en, this message translates to:
  /// **'{count} days'**
  String storyDays(int count);

  /// No description provided for @storyUntil.
  ///
  /// In en, this message translates to:
  /// **'Until…'**
  String get storyUntil;

  /// No description provided for @storyAvailableUntil.
  ///
  /// In en, this message translates to:
  /// **'Available until {deadline}'**
  String storyAvailableUntil(String deadline);

  /// No description provided for @storyChooseNewDeadline.
  ///
  /// In en, this message translates to:
  /// **'Choose a future deadline within the next 30 days.'**
  String get storyChooseNewDeadline;

  /// No description provided for @storyIncludedOnMap.
  ///
  /// In en, this message translates to:
  /// **'Included on Story map'**
  String get storyIncludedOnMap;

  /// No description provided for @storyMapTitle.
  ///
  /// In en, this message translates to:
  /// **'Story map'**
  String get storyMapTitle;

  /// No description provided for @storyMapNoLocations.
  ///
  /// In en, this message translates to:
  /// **'Stories with a shared location appear here until they expire.'**
  String get storyMapNoLocations;

  /// No description provided for @storyMapNoResults.
  ///
  /// In en, this message translates to:
  /// **'No stories in this area.'**
  String get storyMapNoResults;

  /// No description provided for @storyMapVisibleCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 story in this area} other{{count} stories in this area}}'**
  String storyMapVisibleCount(int count);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ar',
    'da',
    'de',
    'en',
    'es',
    'fr',
    'hi',
    'pl',
    'pt',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'da':
      return AppLocalizationsDa();
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'hi':
      return AppLocalizationsHi();
    case 'pl':
      return AppLocalizationsPl();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
