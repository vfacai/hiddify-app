import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hiddify/core/model/environment.dart';

part 'remote_version_entity.freezed.dart';

@Freezed()
abstract class RemoteVersionEntity with _$RemoteVersionEntity {
  const RemoteVersionEntity._();

  const factory RemoteVersionEntity({
    required String version,
    required String buildNumber,
    required String releaseTag,
    required bool preRelease,
    required String url,
    required DateTime publishedAt,
    required Environment flavor,
    @Default(<ReleaseAsset>[]) List<ReleaseAsset> assets,

    /// The "Change Logs" section of the release notes, in Markdown; null when they have none.
    String? changelog,
  }) = _RemoteVersionEntity;

  String get presentVersion => flavor == Environment.prod ? version : "$version ${flavor.name}";

  /// The asset named [name], if the release has it.
  ReleaseAsset? asset(String name) => assets.where((e) => e.name == name).firstOrNull;
}

/// A file of a release: an installer or a package.
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    this.digest,
    this.fallbackUrl,
  });

  final String name;

  /// Primary download address.
  final String url;

  /// Optional second address, tried when the primary address fails.
  final String? fallbackUrl;

  /// Bytes; 0 when the release does not say.
  final int size;

  /// Optional SHA-256 digest, such as `sha256:<hex>`.
  /// When supplied, the downloaded file is checked before installation.
  final String? digest;

  @override
  bool operator ==(Object other) =>
      other is ReleaseAsset && other.name == name && other.url == url && other.fallbackUrl == fallbackUrl && other.size == size && other.digest == digest;

  @override
  int get hashCode => Object.hash(name, url, fallbackUrl, size, digest);
}
