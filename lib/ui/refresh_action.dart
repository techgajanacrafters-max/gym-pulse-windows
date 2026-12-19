import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/gym_store.dart';
import '../main.dart' show firestoreSyncProvider, showMessage;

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
    duration: const Duration(milliseconds: 650),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    _controller.forward(from: 0);
    ref.read(refreshProvider.notifier).state++;
    final sync = ref.read(firestoreSyncProvider);
    final session = ref.read(sessionProvider);
    if (session != null) {
      unawaited(
        sync.connect(
          localRole: session.role,
          ownerName: session.name,
          force: true,
        ),
      );
    }
    if (mounted) showMessage(context, 'Data refreshed');
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _controller,
    child: IconButton(
      tooltip: 'Refresh page data',
      onPressed: _refresh,
      icon: const Icon(Icons.refresh_rounded),
    ),
  );
}
