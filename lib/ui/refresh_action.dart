import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/gym_store.dart';
import '../main.dart';

/// Reloads page data through the shared refresh signal used by screen loaders.
class GymPulseRefreshAction extends ConsumerStatefulWidget {
  const GymPulseRefreshAction({super.key});

  @override
  ConsumerState<GymPulseRefreshAction> createState() =>
      _GymPulseRefreshActionState();
}

class _GymPulseRefreshActionState extends ConsumerState<GymPulseRefreshAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await _controller.forward(from: 0).orCancel;
    } catch (_) {}
    final session = ref.read(sessionProvider);
    if (session != null) {
      try {
        await ref.read(firestoreSyncProvider).connect(
              localRole: session.role,
              ownerName: session.name,
              expectedStaffUid: session.cloudUid,
              force: true,
            );
      } catch (_) {}
    }
    ref.read(refreshProvider.notifier).state++;
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Data refreshed'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: Tween(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: IconButton(
        tooltip: 'Refresh data',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh_rounded),
      ),
    );
  }
}
