import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Anchored adaptive ("smart") banner ad displayed at the bottom of the app.
class SmartBannerAd extends StatefulWidget {
  const SmartBannerAd({super.key});

  static const String androidBannerAdUnitId = 'ca-app-pub-5532434961676334/7259198324';

  @override
  State<SmartBannerAd> createState() => _SmartBannerAdState();
}

class _SmartBannerAdState extends State<SmartBannerAd> {
  BannerAd? _bannerAd;
  AdSize? _adSize;
  bool _isLoaded = false;
  int? _lastLoadedWidth;

  bool get _isMobilePlatform => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isMobilePlatform) return;
    final width = MediaQuery.sizeOf(context).width.truncate();
    if (width > 0 && width != _lastLoadedWidth) {
      _lastLoadedWidth = width;
      _loadAdaptiveBanner(width);
    }
  }

  Future<void> _loadAdaptiveBanner(int width) async {
    try {
      final adaptiveSize =
          await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(width);
      final size = adaptiveSize ?? AdSize.banner;
      if (!mounted) return;

      final previousAd = _bannerAd;
      _bannerAd = null;
      _isLoaded = false;
      await previousAd?.dispose();

      final banner = BannerAd(
        adUnitId: SmartBannerAd.androidBannerAdUnitId,
        size: size,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (ad) {
            if (!mounted) {
              ad.dispose();
              return;
            }
            setState(() {
              _bannerAd = ad as BannerAd;
              _adSize = size;
              _isLoaded = true;
            });
          },
          onAdFailedToLoad: (ad, error) {
            ad.dispose();
            if (mounted) {
              setState(() {
                _bannerAd = null;
                _isLoaded = false;
              });
            }
          },
        ),
      );

      await banner.load();
    } catch (_) {
      // Offline or unsupported environment: collapse banner gracefully.
      if (mounted) {
        setState(() {
          _bannerAd = null;
          _isLoaded = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isLoaded || _bannerAd == null || _adSize == null) {
      return const SizedBox.shrink();
    }
    return Container(
      color: Colors.white,
      alignment: Alignment.center,
      width: double.infinity,
      height: _adSize!.height.toDouble(),
      child: SizedBox(
        width: _adSize!.width.toDouble(),
        height: _adSize!.height.toDouble(),
        child: AdWidget(ad: _bannerAd!),
      ),
    );
  }
}
