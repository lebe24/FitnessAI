import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The user's subscription row from the backend `user_subscriptions` table
/// (written by the RevenueCat webhook — see GET /api/v1/billing/subscription).
class UserSubscription {
  final String plan;
  final String status; // active | cancelled | expired
  final String? store;
  final double? amountPaid;
  final String? currency;
  final DateTime? subscribedAt;
  final DateTime? expiresAt;

  const UserSubscription({
    required this.plan,
    required this.status,
    this.store,
    this.amountPaid,
    this.currency,
    this.subscribedAt,
    this.expiresAt,
  });

  factory UserSubscription.fromJson(Map<String, dynamic> json) {
    return UserSubscription(
      plan: json['plan'] as String? ?? 'unknown',
      status: json['status'] as String? ?? 'active',
      store: json['store'] as String?,
      amountPaid: (json['amount_paid'] as num?)?.toDouble(),
      currency: json['currency'] as String?,
      subscribedAt: DateTime.tryParse(json['subscribed_at'] as String? ?? ''),
      expiresAt: DateTime.tryParse(json['expires_at'] as String? ?? ''),
    );
  }

  bool get isYearly => plan.contains('yearly') || plan.contains('annual');

  String get planLabel => isYearly ? 'Premium · Yearly' : 'Premium · Monthly';

  String get amountLabel {
    if (amountPaid == null) return '';
    final cur = currency ?? '';
    return '$cur ${amountPaid!.toStringAsFixed(2)}'.trim();
  }
}

/// The backend's view of the user's entitlement.
class BillingStatus {
  final bool isPremium;
  final String accessTier;
  final DateTime? trialEndsAt;

  /// Access we granted rather than sold — App Review demo accounts, comps.
  /// Unlocks the app on its own, with no purchase and no RevenueCat grant.
  final bool isComplimentary;

  const BillingStatus({
    required this.isPremium,
    required this.accessTier,
    required this.isComplimentary,
    this.trialEndsAt,
  });

  factory BillingStatus.fromJson(Map<String, dynamic> j) => BillingStatus(
        isPremium: j['is_premium'] as bool? ?? false,
        accessTier: j['access_tier'] as String? ?? 'free',
        isComplimentary: j['is_complimentary'] as bool? ?? false,
        trialEndsAt: DateTime.tryParse(j['trial_ends_at'] as String? ?? ''),
      );
}

/// Reads billing data from the backend (the webhook-fed source of truth).
class BillingRemoteService {
  /// For requests a screen is waiting on. Short by design: this only feeds an
  /// optional details card, so a slow or undeployed backend must not stall the
  /// billing page.
  late final Dio _dio;

  /// For the entitlement check, which nothing is waiting on.
  ///
  /// Cloud Run `fitness-agent` scales to zero, so the first call after an idle
  /// period waits on a container cold start — around twenty seconds. Eight
  /// never reached it, and because nothing retries, a complimentary account
  /// (the App Review demo account included) could spend a whole session locked
  /// out of every gated feature over a timeout that had nothing to do with
  /// their access. This request is fired unawaited at launch, so waiting
  /// costs nothing and answers the question correctly.
  late final Dio _wakeDio;

  static const Duration _uiTimeout   = Duration(seconds: 8);
  static const Duration _wakeTimeout = Duration(seconds: 30);

  BillingRemoteService() {
    _dio     = _client(_uiTimeout);
    _wakeDio = _client(_wakeTimeout);
  }

  Dio _client(Duration timeout) {
    final dio = Dio(BaseOptions(
      baseUrl: Constant.backendUrl,
      // Dio only honours connectTimeout from BaseOptions, so the two budgets
      // need two clients rather than per-request options.
      connectTimeout: timeout,
      receiveTimeout: timeout,
    ));

    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) {
          options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        }
        options.headers['Content-Type'] = 'application/json';
        handler.next(options);
      },
    ));
    return dio;
  }

  /// Whether an error is the backend being asleep or the network misbehaving,
  /// rather than an answer we should believe.
  ///
  /// A dropped TLS handshake arrives as `DioExceptionType.unknown` with the
  /// socket error attached rather than as a connection error, so matching on
  /// the Dio type alone skipped the retry for exactly the failures a retry
  /// exists to absorb.
  static bool _isTransient(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.unknown:
        final cause = e.error;
        return cause is SocketException ||
            cause is HandshakeException ||
            cause is TlsException ||
            cause is HttpException;
      default:
        return false;
    }
  }

  /// The backend's entitlement view, or null when it cannot be reached.
  ///
  /// Null is deliberately *not* "no access": callers must treat an
  /// unreachable backend as unknown and fall back to RevenueCat, so a cold
  /// start or a network blip never strips access from someone entitled.
  Future<BillingStatus?> getStatus() async {
    // Two attempts: the first request is what wakes the container, and once it
    // is up the second lands immediately. A grant missed here is not retried
    // anywhere else in the session.
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final res = await _wakeDio.get('api/v1/billing/status');
        final data = res.data;
        if (data is! Map) return null;
        return BillingStatus.fromJson(Map<String, dynamic>.from(data));
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (attempt == 1 && _isTransient(e)) {
          // A handshake torn down on the first packet comes back instantly;
          // retrying in the same millisecond usually fails the same way.
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        if (code != 404 && code != 401 && code != 403) {
          debugPrint('BillingRemoteService.getStatus failed: $e');
        }
        return null;
      } catch (e) {
        debugPrint('BillingRemoteService.getStatus failed: $e');
        return null;
      }
    }
    return null;
  }

  /// Latest subscription row, or null when the user never subscribed
  /// (or the request fails — billing UI treats both as "no details").
  Future<UserSubscription?> getSubscription() async {
    try {
      final res = await _dio.get('api/v1/billing/subscription');
      final data = res.data;
      if (data == null || data is! Map<String, dynamic>) return null;
      return UserSubscription.fromJson(data);
    } on DioException catch (e) {
      // 404 just means the billing endpoints aren't deployed yet — an
      // expected state, not worth a stack trace in the console. 401/403
      // means the session expired, which the auth layer handles.
      final code = e.response?.statusCode;
      if (code != 404 && code != 401 && code != 403) {
        debugPrint('BillingRemoteService.getSubscription failed: $e');
      }
      return null;
    } catch (e) {
      debugPrint('BillingRemoteService.getSubscription failed: $e');
      return null;
    }
  }
}
