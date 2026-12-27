/// Source baseline blockers, not a user-editable approval form.
/// A field observation, support export or compile flag cannot clear them.
enum BetaBlocker {
  nativeProgramMix,
  integratedTourRuntime,
  androidIosRunner,
  physicalMediaAndResourceTests,
  productionNetworkSecurity,
  localizationAccessibility,
  privacyRightsAndStoreReview,
  ownerPackageAuthorization,
}

extension BetaBlockerDescription on BetaBlocker {
  String get label => switch (this) {
    BetaBlocker.nativeProgramMix => 'Actual microphone + soundtrack outgoing audio',
    BetaBlocker.integratedTourRuntime => 'Integrated director, route cue and guest program',
    BetaBlocker.androidIosRunner => 'Native Android/iOS runner and permissions',
    BetaBlocker.physicalMediaAndResourceTests => 'Physical media, lifecycle, memory and battery evidence',
    BetaBlocker.productionNetworkSecurity => 'Production authentication, transport and abuse review',
    BetaBlocker.localizationAccessibility => 'App-wide language and accessibility checks',
    BetaBlocker.privacyRightsAndStoreReview => 'Final privacy, media rights and store disclosures',
    BetaBlocker.ownerPackageAuthorization => 'Owner approval of the specific test package',
  };
  String get remaining => switch (this) {
    BetaBlocker.nativeProgramMix => 'Android typed PCM source candidate exists; actual audible program, iOS and WAN mix unverified',
    BetaBlocker.integratedTourRuntime => 'Local roles and route/room controls connected in source; end-to-end field operation unverified',
    BetaBlocker.androidIosRunner => 'Android source staging candidate; Android cross-build, plugin runtime and iOS runner unverified',
    BetaBlocker.physicalMediaAndResourceTests => 'No measured latency, capacity, battery, memory or physical camera/audio proof',
    BetaBlocker.productionNetworkSecurity => 'Trusted LAN trial only; production identity and signaling review pending',
    BetaBlocker.localizationAccessibility => 'Coordination localization exists; full app and device accessibility pending',
    BetaBlocker.privacyRightsAndStoreReview => 'Local controls exist; production rights, backup and store review pending',
    BetaBlocker.ownerPackageAuthorization => 'No APK, AAB or IPA authorized',
  };
}

/// Intentionally no mutable readiness toggles or environment overrides.
class BetaReadiness {
  const BetaReadiness();
  List<BetaBlocker> get blockers => BetaBlocker.values;
  bool get packageReady => false;
}
