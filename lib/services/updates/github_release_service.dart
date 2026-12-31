import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:path/path.dart' as p;

/// Typed exception surfaced when GitHub's unauthenticated API rate limit
/// (60 req/hr per IP) is exhausted.
class UpdateRateLimitException extends UserFacingException {
  const UpdateRateLimitException(super.message, {this.resetAt});

  final DateTime? resetAt;
}

/// Result of querying GitHub Releases with optional HTTP `ETag` revalidation.
class GitHubReleaseFetchResult {
  const GitHubReleaseFetchResult({this.release, this.etag, this.notModified = false});

  final GitHubRelease? release;
  final String? etag;
  final bool notModified;
}

/// Result of downloading and optionally SHA-256 verifying a release asset.
class DownloadedUpdateFile {
  const DownloadedUpdateFile({required this.filePath, required this.sha256, required this.checksumVerified, required this.bytesWritten});

  final String filePath;
  final String sha256;

  /// `true` when verified against `SHA256SUMS.txt` or GitHub's asset `digest`,
  /// `false` when no checksum was published for this asset.
  final bool checksumVerified;
  final int bytesWritten;
}

typedef UpdateDownloadProgressCallback =
    void Function({required int receivedBytes, required int totalBytes, required double bytesPerSecond});

/// Queries GitHub Releases API (with `ETag` / `304 Not Modified` rate-limit
/// preservation) and streams release downloads with single-pass SHA-256
/// integrity verification.
class GitHubReleaseService {
  GitHubReleaseService({
    required this.config,
    Dio Function()? dioFactory,
    Future<Directory> Function()? downloadRootProvider,
    DateTime Function()? nowProvider,
  }) : _dioFactory = dioFactory,
       _downloadRootProvider = downloadRootProvider ?? resolveAppTempRoot,
       _nowProvider = nowProvider ?? DateTime.now;

  static const int _maxChecksumManifestBytes = 256 * 1024;

  final AppUpdateConfig config;
  final Dio Function()? _dioFactory;
  final Future<Directory> Function() _downloadRootProvider;
  final DateTime Function() _nowProvider;

  Dio _createClient({Duration receiveTimeout = const Duration(seconds: 20)}) {
    if (_dioFactory != null) return _dioFactory();
    return DioClient.createDio(
      baseUrl: config.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: receiveTimeout,
      headers: {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': '${config.userAgentPrefix}-Updater',
      },
    );
  }

  /// Fetches the latest eligible [GitHubRelease] for [config].
  ///
  /// When [etag] and [cachedRelease] are supplied, sends `If-None-Match` so
  /// unchanged releases return `304 Not Modified` without counting against
  /// GitHub's unauthenticated rate limit.
  Future<GitHubReleaseFetchResult> fetchLatestRelease({
    bool includePrereleases = false,
    String? etag,
    GitHubRelease? cachedRelease,
    String? appVersion,
  }) async {
    final dio = _createClient();
    final url = includePrereleases ? config.releasesListApiUrl : config.latestReleaseApiUrl;
    final queryParameters = includePrereleases ? const <String, dynamic>{'per_page': 15} : null;

    final headers = <String, dynamic>{
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      'User-Agent': appVersion != null && appVersion.isNotEmpty
          ? '${config.userAgentPrefix}/$appVersion'
          : '${config.userAgentPrefix}-Updater',
    };
    if (etag != null && etag.trim().isNotEmpty && cachedRelease != null) {
      headers['If-None-Match'] = etag.trim();
    }

    try {
      final response = await dio.get<dynamic>(
        url,
        queryParameters: queryParameters,
        options: Options(
          headers: headers,
          validateStatus: (status) => status != null && ((status >= 200 && status < 300) || status == 304 || status == 404),
        ),
      );

      final responseEtag = response.headers.value('etag');

      if (response.statusCode == 304) {
        return GitHubReleaseFetchResult(release: cachedRelease, etag: responseEtag ?? etag, notModified: true);
      }

      if (response.statusCode == 404) {
        // Repo may exist without any stable release yet (e.g. only prereleases or no releases).
        return GitHubReleaseFetchResult(release: null, etag: responseEtag);
      }

      final data = response.data;
      if (!includePrereleases) {
        if (data is Map) {
          final release = GitHubRelease.fromGitHubJson(data.map((k, v) => MapEntry(k.toString(), v)));
          return GitHubReleaseFetchResult(release: release.isDraft ? null : release, etag: responseEtag);
        }
        throw const UserFacingException('GitHub returned an unexpected release response.');
      }

      if (data is List) {
        final candidates = <GitHubRelease>[
          for (final item in data)
            if (item is Map) GitHubRelease.fromGitHubJson(item.map((k, v) => MapEntry(k.toString(), v))),
        ].where((r) => !r.isDraft).toList(growable: false);

        if (candidates.isEmpty) {
          return GitHubReleaseFetchResult(release: null, etag: responseEtag);
        }

        final best = _selectNewestRelease(candidates);
        return GitHubReleaseFetchResult(release: best, etag: responseEtag);
      }

      throw const UserFacingException('GitHub returned an unexpected releases list.');
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  /// Resolves the expected SHA-256 hex checksum for [asset], first checking the
  /// asset's own `digest` field and falling back to fetching `SHA256SUMS.txt`
  /// when present on [release].
  Future<String?> resolveExpectedSha256(ReleaseAsset asset, {GitHubRelease? release, CancelToken? cancelToken}) async {
    if (asset.sha256 != null && asset.sha256!.isNotEmpty) {
      return asset.sha256!.toLowerCase();
    }
    final checksumAsset = release?.checksumAsset;
    if (checksumAsset == null || !checksumAsset.hasSecureDownloadUrl) return null;

    try {
      final dio = _createClient(receiveTimeout: const Duration(seconds: 15));
      final response = await dio.get<String>(
        checksumAsset.downloadUrl,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.plain, headers: const {'Accept': 'text/plain'}),
      );
      final body = response.data ?? '';
      if (body.length > _maxChecksumManifestBytes) {
        Log.w('Ignoring oversized checksum manifest (${body.length} chars).');
        return null;
      }
      final map = ChecksumManifestParser.parse(body);
      return map[asset.name];
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      Log.w('Could not fetch checksum manifest ${checksumAsset.name}: ${e.message}');
      return null;
    } catch (e) {
      Log.w('Could not parse checksum manifest ${checksumAsset.name}: $e');
      return null;
    }
  }

  /// Downloads [asset] to `<tempRoot>/updates/<safeName>` with streaming
  /// progress callbacks and single-pass SHA-256 verification.
  ///
  /// Deletes any incomplete or checksum-mismatched temporary file automatically.
  Future<DownloadedUpdateFile> downloadAsset(
    ReleaseAsset asset, {
    GitHubRelease? release,
    CancelToken? cancelToken,
    UpdateDownloadProgressCallback? onProgress,
    VoidCallbackLike? onVerifying,
  }) async {
    if (!asset.hasSecureDownloadUrl) {
      throw const UserFacingException('Release asset does not have a valid HTTPS download URL.');
    }

    final expectedSha256 = await resolveExpectedSha256(asset, release: release, cancelToken: cancelToken);

    final tempRoot = await _downloadRootProvider();
    final updatesDir = Directory(p.join(tempRoot.path, 'updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final safeName = _sanitizeFileName(asset.name);
    final finalPath = p.join(updatesDir.path, safeName);
    final partPath = '$finalPath.part';
    final partFile = File(partPath);
    final finalFile = File(finalPath);

    if (await partFile.exists()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }

    final dio = _createClient(receiveTimeout: const Duration(minutes: 10));
    IOSink? fileSink;
    try {
      final response = await dio.get<ResponseBody>(
        asset.downloadUrl,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.stream, followRedirects: true, maxRedirects: 5),
      );

      final body = response.data;
      if (body == null) {
        throw const UserFacingException('Download stream was empty.');
      }

      final headerLength = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '');
      final totalBytes = (headerLength != null && headerLength > 0) ? headerLength : asset.sizeBytes;

      fileSink = partFile.openWrite();
      final digestSink = _SingleDigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);

      var received = 0;
      var windowBytes = 0;
      var windowStart = _nowProvider();
      var smoothedBps = 0.0;

      await for (final chunk in body.stream) {
        if (cancelToken?.isCancelled ?? false) {
          throw DioException.requestCancelled(requestOptions: response.requestOptions, reason: 'Cancelled by user');
        }
        fileSink.add(chunk);
        hashInput.add(chunk);
        received += chunk.length;
        windowBytes += chunk.length;

        final now = _nowProvider();
        final elapsedMs = now.difference(windowStart).inMilliseconds;
        if (elapsedMs >= 250 || (totalBytes > 0 && received >= totalBytes)) {
          final instantBps = elapsedMs > 0 ? (windowBytes * 1000.0 / elapsedMs) : smoothedBps;
          smoothedBps = smoothedBps <= 0 ? instantBps : (smoothedBps * 0.6 + instantBps * 0.4);
          windowBytes = 0;
          windowStart = now;
          onProgress?.call(receivedBytes: received, totalBytes: totalBytes, bytesPerSecond: smoothedBps);
        }
      }

      onVerifying?.call();
      await fileSink.flush();
      await fileSink.close();
      fileSink = null;
      hashInput.close();

      final actualSha256 = digestSink.digest.toString().toLowerCase();
      if (expectedSha256 != null && actualSha256 != expectedSha256) {
        await _safeDelete(partFile);
        throw const UserFacingException('Downloaded update failed SHA-256 integrity verification and was deleted.');
      }

      if (await finalFile.exists()) {
        await _safeDelete(finalFile);
      }
      await partFile.rename(finalPath);

      return DownloadedUpdateFile(
        filePath: finalPath,
        sha256: actualSha256,
        checksumVerified: expectedSha256 != null,
        bytesWritten: received,
      );
    } on DioException catch (e) {
      await _closeQuietly(fileSink);
      await _safeDelete(partFile);
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      throw _mapDioError(e, isDownload: true);
    } catch (e) {
      await _closeQuietly(fileSink);
      await _safeDelete(partFile);
      rethrow;
    }
  }

  static GitHubRelease _selectNewestRelease(List<GitHubRelease> releases) {
    var best = releases.first;
    for (var i = 1; i < releases.length; i++) {
      final candidate = releases[i];
      final bestVer = best.parsedVersion;
      final candVer = candidate.parsedVersion;
      if (bestVer != null && candVer != null) {
        if (candVer.compareTo(bestVer) > 0) {
          best = candidate;
        }
      } else if (candidate.publishedAt != null && (best.publishedAt == null || candidate.publishedAt!.isAfter(best.publishedAt!))) {
        best = candidate;
      }
    }
    return best;
  }

  UserFacingException _mapDioError(DioException e, {bool isDownload = false}) {
    final status = e.response?.statusCode;
    final headers = e.response?.headers;

    if (status == 403 || status == 429) {
      final remaining = int.tryParse(headers?.value('x-ratelimit-remaining') ?? '');
      final resetEpoch = int.tryParse(headers?.value('x-ratelimit-reset') ?? '');
      final resetAt = resetEpoch != null ? DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000, isUtc: true) : null;
      final bodyText = _extractBodyText(e.response?.data).toLowerCase();
      if (status == 429 || remaining == 0 || bodyText.contains('rate limit')) {
        final resetHint = resetAt != null ? ' Try again after ${_formatResetTime(resetAt)}.' : ' Please try again later.';
        return UpdateRateLimitException('GitHub API rate limit reached.$resetHint', resetAt: resetAt);
      }
    }

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return UserFacingException(
        isDownload ? 'Update download timed out. Please try again.' : 'Timed out while contacting GitHub Releases.',
      );
    }

    if (e.type == DioExceptionType.connectionError || e.error is SocketException) {
      return const UserFacingException('Unable to reach GitHub. Check your internet connection and try again.');
    }

    if (status != null) {
      return UserFacingException(isDownload ? 'Update download failed (HTTP $status).' : 'GitHub Releases check failed (HTTP $status).');
    }

    return UserFacingException(isDownload ? 'Update download failed.' : 'Could not check GitHub Releases.');
  }

  static String _extractBodyText(Object? data) {
    if (data == null) return '';
    if (data is String) return data;
    if (data is Map) return jsonEncode(data);
    return '$data';
  }

  static String _formatResetTime(DateTime utcReset) {
    final local = utcReset.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static String _sanitizeFileName(String raw) {
    final base = p.basename(raw).trim();
    final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'update_package.bin' : cleaned;
  }

  static Future<void> _closeQuietly(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

typedef VoidCallbackLike = void Function();

class _SingleDigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest {
    final d = _digest;
    if (d == null) throw StateError('SHA-256 digest was not finalized.');
    return d;
  }

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}
