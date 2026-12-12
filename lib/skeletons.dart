import 'package:flutter/material.dart';

import 'theme.dart';

/// A light shimmer sweep over placeholder blocks, so lists and cards keep their
/// shape while data loads instead of showing blank space or jumping.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (BuildContext context, Widget? child) {
        final double slide = -1.6 + 3.2 * _controller.value;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (Rect bounds) => LinearGradient(
            colors: <Color>[
              C.line.withValues(alpha: 0.45),
              C.line.withValues(alpha: 0.95),
              C.line.withValues(alpha: 0.45),
            ],
            stops: const <double>[0.3, 0.5, 0.7],
            begin: Alignment(slide - 1, 0),
            end: Alignment(slide + 1, 0),
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 6,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: C.line,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Same footprint as a ride card, so nothing moves when the data lands.
class RideCardSkeleton extends StatelessWidget {
  const RideCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: C.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const SkeletonBox(width: 40, height: 40, radius: 12),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const <Widget>[
                      SkeletonBox(width: 190, height: 13),
                      SizedBox(height: 6),
                      SkeletonBox(width: 120, height: 10),
                    ],
                  ),
                ),
                const SkeletonBox(width: 44, height: 14),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: const <Widget>[
                SkeletonBox(width: 90, height: 10),
                SizedBox(width: 14),
                SkeletonBox(width: 60, height: 10),
                SizedBox(width: 14),
                SkeletonBox(width: 50, height: 10),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: const <Widget>[
                SkeletonBox(width: 70, height: 10),
                Spacer(),
                SkeletonBox(width: 64, height: 10),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class RideListSkeleton extends StatelessWidget {
  const RideListSkeleton({super.key, this.count = 4});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List<Widget>.generate(
        count,
        (int i) => const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: RideCardSkeleton(),
        ),
      ),
    );
  }
}

/// Full-screen list placeholder used while a tab loads its first page.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, this.count = 4, this.header = true});

  final int count;
  final bool header;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        if (header) ...<Widget>[
          const Shimmer(child: SkeletonBox(width: 140, height: 20)),
          const SizedBox(height: 16),
        ],
        RideListSkeleton(count: count),
      ],
    );
  }
}
