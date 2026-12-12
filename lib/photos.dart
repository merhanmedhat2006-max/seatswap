import 'package:flutter/material.dart';

import 'repo.dart';
import 'theme.dart';

/// One signed-URL read per stored photo, shared across the screen, so a list of
/// cards does not ask the same question again for every rebuild.
class PhotoCache {
  static final Map<String, String?> _urls = <String, String?>{};

  static Future<String?> url(SeatRepo repo, String path, String bucket) async {
    if (path.isEmpty) return null;
    final String key = '$bucket/$path';
    if (_urls.containsKey(key)) return _urls[key];
    final String? url = await repo.signedLicenceUrl(path, bucket: bucket);
    _urls[key] = url;
    return url;
  }

  static void forget(String path, String bucket) {
    _urls.remove('$bucket/$path');
  }
}

/// A round profile picture: the driver's avatar, with initials as the fallback
/// when he has not uploaded one.
class AvatarPhoto extends StatefulWidget {
  const AvatarPhoto({
    super.key,
    required this.repo,
    required this.path,
    required this.name,
    this.size = 40,
    this.bucket = 'avatars',
  });

  final SeatRepo repo;
  final String path;
  final String name;
  final double size;
  final String bucket;

  @override
  State<AvatarPhoto> createState() => _AvatarPhotoState();
}

class _AvatarPhotoState extends State<AvatarPhoto> {
  String? _url;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AvatarPhoto old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    final String? url =
        await PhotoCache.url(widget.repo, widget.path, widget.bucket);
    if (mounted) {
      setState(() {
        _url = url;
        _done = true;
      });
    }
  }

  String get _initials {
    final String n = widget.name.trim();
    if (n.isEmpty) return 'S';
    final List<String> parts = n.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    if (!_done || _url == null) {
      return CircleAvatar(
        radius: widget.size / 2,
        backgroundColor: C.navy.withValues(alpha: 0.08),
        child: Text(_initials,
            style: TextStyle(
                fontSize: widget.size * 0.34,
                fontWeight: FontWeight.w800,
                color: C.navy)),
      );
    }
    return CircleAvatar(
      radius: widget.size / 2,
      backgroundColor: C.navy.withValues(alpha: 0.08),
      backgroundImage: NetworkImage(_url!),
      onBackgroundImageError: (Object e, StackTrace? s) {},
    );
  }
}

/// A rounded rectangle photo, used for the car.
class RectPhoto extends StatefulWidget {
  const RectPhoto({
    super.key,
    required this.repo,
    required this.path,
    required this.bucket,
    this.height = 120,
    this.width = 150,
  });

  final SeatRepo repo;
  final String path;
  final String bucket;
  final double height;
  final double width;

  @override
  State<RectPhoto> createState() => _RectPhotoState();
}

class _RectPhotoState extends State<RectPhoto> {
  String? _url;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final String? url =
        await PhotoCache.url(widget.repo, widget.path, widget.bucket);
    if (mounted) {
      setState(() {
        _url = url;
        _done = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_done || _url == null) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        _url!,
        height: widget.height,
        width: widget.width,
        fit: BoxFit.cover,
        errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
            const SizedBox.shrink(),
      ),
    );
  }
}
