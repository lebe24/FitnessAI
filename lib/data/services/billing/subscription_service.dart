import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

/// RevenueCat entitlement that unlocks BeFit Pro.
///
/// This is the entitlement **identifier** from the RevenueCat dashboard
/// (Project → Entitlements) — the left-hand column, not the description.
/// A mismatch fails silently: purchases succeed but nothing unlocks. When
/// the expected identifier is missing, [_onCustomerInfo] logs whatever
/// identifiers the account actually has, so the real value is visible in
/// the debug console rather than guessed at.
const String kProEntitlement = 'Befit AI - fitness Pro';

/// What went wrong on a purchase, in terms the UI can act on.
enum PurchaseOutcome {
  success,
  cancelled,        // user backed out — not an error, say nothing
  pending,          // deferred (e.g. Ask to Buy); entitlement may arrive later
  alreadyOwned,     // suggest Restore
  paymentDisabled,  // purchases restricted on the device
  networkError,
  storeError,
  notConfigured,    // no SDK key — billing is off in this build
}

/// Result of a purchase attempt: the outcome plus a message worth showing.
class PurchaseResult {
  final PurchaseOutcome outcome;
  final String? message;
  const PurchaseResult(this.outcome, [this.message]);

  bool get isSuccess => outcome == PurchaseOutcome.success;
  /// Cancellation is a normal user choice — don't surface it as a failure.
  bool get shouldShowMessage =>
      outcome != PurchaseOutcome.success && outcome != PurchaseOutcome.cancelled;
}

/// Wraps the RevenueCat SDK: configuration, offerings, purchase, restore, and
/// entitlement state.
///
/// Degrades to a no-op when `REVENUECAT_IOS_API_KEY` is absent from .env —
/// [isConfigured] stays false and the billing UI shows its "coming soon"
/// fallback, so an unconfigured build never crashes.
///
/// The backend learns about entitlement changes independently via the
/// RevenueCat webhook (`POST /api/v1/billing/webhook`); this service only
/// drives the client.
class SubscriptionService extends ChangeNotifier {
  bool _configured = false;
  bool _isPro = false;
  Offerings? _offerings;
  CustomerInfo? _customerInfo;

  bool get isConfigured => _configured;

  /// Whether the Pro entitlement is currently active.
  bool get isPro => _isPro;

  Offerings? get offerings => _offerings;
  CustomerInfo? get customerInfo => _customerInfo;

  // ── Configuration ──────────────────────────────────────────────────────────

  /// Configure the SDK, identified by the Supabase auth UUID so entitlements
  /// follow the account across devices and the backend webhook can map
  /// `app_user_id` to a `user_profiles` row. Safe to call repeatedly.
  Future<void> init(String? supabaseUserId) async {
    if (_configured) {
      if (supabaseUserId != null && supabaseUserId.isNotEmpty) {
        await _logInIfNeeded(supabaseUserId);
      }
      return;
    }

    final apiKey = Platform.isIOS
        ? dotenv.env['REVENUECAT_IOS_API_KEY']
        : dotenv.env['REVENUECAT_ANDROID_API_KEY'];
    if (apiKey == null || apiKey.isEmpty) {
      debugPrint('SubscriptionService: no RevenueCat API key — billing disabled');
      return;
    }

    try {
      // Verbose logs in debug only; they're noisy and leak product data.
      await Purchases.setLogLevel(
          kDebugMode ? LogLevel.debug : LogLevel.error);

      final config = PurchasesConfiguration(apiKey);
      if (supabaseUserId != null && supabaseUserId.isNotEmpty) {
        config.appUserID = supabaseUserId;
      }
      await Purchases.configure(config);

      // Fires on renewal, expiry, restore, and cross-device changes — the
      // single source of truth for entitlement state.
      Purchases.addCustomerInfoUpdateListener(_onCustomerInfo);
      _configured = true;
      await refresh();
    } catch (e) {
      debugPrint('SubscriptionService: configure failed — $e');
    }
  }

  Future<void> _logInIfNeeded(String userId) async {
    try {
      if (await Purchases.appUserID != userId) {
        final result = await Purchases.logIn(userId);
        _onCustomerInfo(result.customerInfo);
      }
    } catch (e) {
      debugPrint('SubscriptionService: logIn failed — $e');
    }
  }

  /// Call on sign-out so the next user doesn't inherit these entitlements.
  Future<void> logOut() async {
    if (!_configured) return;
    try {
      _onCustomerInfo(await Purchases.logOut());
    } catch (e) {
      debugPrint('SubscriptionService: logOut failed — $e');
    }
  }

  void _onCustomerInfo(CustomerInfo info) {
    _customerInfo = info;
    final active = info.entitlements.active.containsKey(kProEntitlement);

    // A wrong identifier is invisible otherwise — the purchase succeeds and
    // the user simply stays locked out. If the account has entitlements but
    // not ours, name them so the mismatch is obvious.
    if (kDebugMode && !active && info.entitlements.all.isNotEmpty) {
      final known = info.entitlements.all.keys.toList();
      if (!known.contains(kProEntitlement)) {
        debugPrint('SubscriptionService: entitlement "$kProEntitlement" not '
            'found. This account has: $known — update kProEntitlement to match.');
      }
    }

    if (active != _isPro) {
      _isPro = active;
    }
    notifyListeners();
  }

  /// True when the SDK is configured but the store returned no products.
  ///
  /// Normal during setup: it means the products aren't live in App Store
  /// Connect yet (or the Paid Apps agreement isn't active). Entitlements
  /// still work — only purchasing is unavailable.
  bool get productsUnavailable => _configured && _offerings?.current == null;

  /// Re-read entitlements and offerings.
  ///
  /// The two are fetched independently: offerings fail whenever products
  /// aren't configured yet, and that must not stop us reading entitlement
  /// state (a user can hold Pro via a promo or another platform even when
  /// this store has no products).
  Future<void> refresh() async {
    if (!_configured) return;

    try {
      _onCustomerInfo(await Purchases.getCustomerInfo());
    } catch (e) {
      debugPrint('SubscriptionService: customer info failed — $e');
    }

    try {
      _offerings = await Purchases.getOfferings();
      if (_offerings?.current == null) {
        // Distinguish "no offerings at all" from "offerings exist but none is
        // marked Current" — they look identical from the UI but need
        // different fixes in the dashboard.
        final all = _offerings?.all.keys.toList() ?? const [];
        if (all.isEmpty) {
          debugPrint('SubscriptionService: no offerings exist. Create one in '
              'RevenueCat → Offerings and add Monthly/Annual packages.');
        } else {
          debugPrint('SubscriptionService: offerings exist $all but none is '
              'marked Current. Set one as Current in RevenueCat → Offerings.');
        }
      } else {
        final pkgs = _offerings!.current!.availablePackages
            .map((p) => p.identifier)
            .toList();
        debugPrint('SubscriptionService: offering '
            '"${_offerings!.current!.identifier}" loaded with packages $pkgs');
      }
    } on PlatformException catch (e) {
      // CONFIGURATION_ERROR is the expected state before products are live in
      // App Store Connect. Log one actionable line instead of the SDK's wall
      // of text on every refresh.
      if (PurchasesErrorHelper.getErrorCode(e) ==
          PurchasesErrorCode.configurationError) {
        debugPrint('SubscriptionService: products not available yet — create '
            'them in App Store Connect, sign the Paid Apps agreement, and '
            'attach them to an Offering. Purchasing stays disabled until then.');
      } else {
        debugPrint('SubscriptionService: offerings failed — $e');
      }
    } catch (e) {
      debugPrint('SubscriptionService: offerings failed — $e');
    }

    notifyListeners();
  }

  // ── Packages ───────────────────────────────────────────────────────────────

  /// Every package in the current offering, in display order.
  List<Package> get availablePackages =>
      _offerings?.current?.availablePackages ?? const [];

  Package? get monthly => _offerings?.current?.monthly;
  Package? get yearly => _offerings?.current?.annual;

  // ── Introductory offer ─────────────────────────────────────────────────────

  /// The free trial attached to [package], or to the default package, as the
  /// store actually reports it.
  ///
  /// Read from StoreKit rather than hardcoded so the app can never promise a
  /// trial that App Store Connect is not configured to honour. A sandbox
  /// purchase that charged immediately is exactly what a hardcoded
  /// "7-day free trial" label hides.
  TrialOffer? trialOffer([Package? package]) {
    final p = package ?? yearly ?? monthly;
    final intro = p?.storeProduct.introductoryPrice;
    // A non-zero introductory price is a *discount*, not a free trial, and
    // must not be described as one.
    if (intro == null || intro.price > 0) return null;
    return TrialOffer(
      units: intro.periodNumberOfUnits,
      unit: intro.periodUnit,
    );
  }

  /// Whether the store is offering any free trial at all right now.
  bool get hasFreeTrial => trialOffer() != null;

  /// Whether *this* Apple Account can still take the introductory offer.
  ///
  /// [trialOffer] only says the product has a trial attached; it says nothing
  /// about whether the person in front of us may have it. Apple grants one
  /// introductory offer per subscription group per Apple Account, forever.
  /// Offering "start your free trial" to someone who used theirs last month
  /// promises something the purchase sheet will then refuse to honour — they
  /// tap expecting free and get charged.
  ///
  /// Unknown counts as eligible: the check needs the network, and refusing to
  /// mention a trial because a request failed loses a real trial start. Apple
  /// makes the actual decision at purchase either way.
  Future<bool> isEligibleForTrial([Package? package]) async {
    final p = package ?? yearly ?? monthly;
    final productId = p?.storeProduct.identifier;
    if (productId == null) return false;

    try {
      final result =
          await Purchases.checkTrialOrIntroductoryPriceEligibility([productId]);
      final status = result[productId]?.status;
      return status != IntroEligibilityStatus.introEligibilityStatusIneligible &&
          status !=
              IntroEligibilityStatus.introEligibilityStatusNoIntroOfferExists;
    } catch (e) {
      debugPrint('SubscriptionService: eligibility check failed — $e');
      return true;
    }
  }

  /// The package the trial sheet should buy — annual by default, since that is
  /// where the offer is configured and what the offering leads with.
  Package? get defaultPackage => yearly ?? monthly;

  // ── Entitlement detail ─────────────────────────────────────────────────────

  EntitlementInfo? get _proEntitlement =>
      _customerInfo?.entitlements.active[kProEntitlement];

  /// When the current period ends — the renewal date, or the cut-off date if
  /// the user has cancelled (see [willRenew]).
  DateTime? get expirationDate {
    final raw = _proEntitlement?.expirationDate;
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// True when the user cancelled but still has paid time remaining.
  bool get willRenew => _proEntitlement?.willRenew ?? false;

  /// When the App Store last failed to charge for Pro, while access continues
  /// in the grace period. Null when there is no payment problem.
  DateTime? get billingIssueAt {
    final raw = _proEntitlement?.billingIssueDetectedAt;
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// e.g. "monthly" / "yearly" — which product granted the entitlement.
  String? get activeProductId => _proEntitlement?.productIdentifier;

  /// Localised price of the product the entitlement came from.
  ///
  /// Null when offerings have not loaded, or when the active product is not
  /// among them — never a guess. A renewal notice quoting the wrong figure is
  /// worse than one that quotes none.
  String? get activePriceString {
    final id = activeProductId;
    if (id == null) return null;
    for (final package in availablePackages) {
      if (package.storeProduct.identifier == id) {
        return package.storeProduct.priceString;
      }
    }
    return null;
  }

  bool get isInTrial =>
      _proEntitlement?.periodType == PeriodType.trial;

  // ── Purchase ───────────────────────────────────────────────────────────────

  /// Launch the store purchase flow for [package].
  Future<PurchaseResult> purchase(Package package) async {
    if (!_configured) {
      return const PurchaseResult(
          PurchaseOutcome.notConfigured, 'Billing is not available yet.');
    }
    try {
      final info = await Purchases.purchasePackage(package);
      _onCustomerInfo(info);
      final result = _isPro
          ? const PurchaseResult(PurchaseOutcome.success)
          : const PurchaseResult(PurchaseOutcome.pending,
              'Purchase is processing — Pro unlocks once it completes.');
      _trackPurchase(package, result.outcome);
      return result;
    } on PlatformException catch (e) {
      final result = _mapError(e);
      _trackPurchase(package, result.outcome);
      return result;
    } catch (e) {
      debugPrint('SubscriptionService: purchase failed — $e');
      return const PurchaseResult(
          PurchaseOutcome.storeError, 'Purchase failed. You were not charged.');
    }
  }

  /// Translate a store error into something the UI can act on. Notably,
  /// cancellation is not treated as a failure.
  PurchaseResult _mapError(PlatformException e) {
    final code = PurchasesErrorHelper.getErrorCode(e);
    switch (code) {
      case PurchasesErrorCode.purchaseCancelledError:
        return const PurchaseResult(PurchaseOutcome.cancelled);
      case PurchasesErrorCode.paymentPendingError:
        return const PurchaseResult(PurchaseOutcome.pending,
            'Purchase pending approval — Pro unlocks once it clears.');
      case PurchasesErrorCode.productAlreadyPurchasedError:
        return const PurchaseResult(PurchaseOutcome.alreadyOwned,
            'You already own this — tap Restore Purchases.');
      case PurchasesErrorCode.purchaseNotAllowedError:
      case PurchasesErrorCode.storeProblemError:
        return const PurchaseResult(PurchaseOutcome.paymentDisabled,
            'Purchases are not allowed on this device.');
      case PurchasesErrorCode.networkError:
        return const PurchaseResult(PurchaseOutcome.networkError,
            'Network problem — check your connection and try again.');
      default:
        debugPrint('SubscriptionService: purchase error $code — ${e.message}');
        return PurchaseResult(PurchaseOutcome.storeError,
            'Purchase failed. You were not charged.');
    }
  }

  void _trackPurchase(Package package, PurchaseOutcome outcome) {
    Analytics.track(AnalyticsEvents.purchaseResult, {
      'outcome': outcome.name,
      'product': package.storeProduct.identifier,
    });
  }

  /// Restore previous purchases. **Apple requires this on any paywall.**
  Future<bool> restore() async {
    if (!_configured) return false;
    try {
      _onCustomerInfo(await Purchases.restorePurchases());
      Analytics.track(AnalyticsEvents.restoreResult, {'restored': _isPro});
      return _isPro;
    } catch (e) {
      debugPrint('SubscriptionService: restore failed — $e');
      return false;
    }
  }
}


/// A free introductory period, described the way the store reports it.
class TrialOffer {
  final int units;
  final PeriodUnit unit;

  const TrialOffer({required this.units, required this.unit});

  /// e.g. "7-day", "1-week", "3-month" — used inline in a button label.
  String get label {
    final name = switch (unit) {
      PeriodUnit.day => 'day',
      PeriodUnit.week => 'week',
      PeriodUnit.month => 'month',
      PeriodUnit.year => 'year',
      PeriodUnit.unknown => 'day',
    };
    return '$units-$name';
  }

  /// e.g. "7 days", "1 week" — used in sentences.
  String get phrase {
    final name = switch (unit) {
      PeriodUnit.day => 'day',
      PeriodUnit.week => 'week',
      PeriodUnit.month => 'month',
      PeriodUnit.year => 'year',
      PeriodUnit.unknown => 'day',
    };
    return '$units $name${units == 1 ? '' : 's'}';
  }
}
