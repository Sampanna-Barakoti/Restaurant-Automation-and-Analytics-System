import '../../core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/api/api_client.dart';

/// A strip saying DEMO DATA while the server runs on the seeded demo database (GET /meta),
/// so synthetic figures are never mistaken for real sales.
class DemoBanner extends StatelessWidget {
  const DemoBanner({super.key});

  /// Asked once per app run; a failed check is retried on the next build. Tests may preset it.
  static Future<bool>? isDemo;

  static Future<bool> _check(ApiClient api) async {
    try {
      final res = await api.dio.get<Map<String, dynamic>>('/meta');
      return res.data?['data_source'] == 'demo';
    } catch (_) {
      isDemo = null;
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: isDemo ??= _check(context.read<ApiClient>()),
      builder: (context, snap) {
        if (snap.data != true) return const SizedBox.shrink();
        return Semantics(
          container: true,
          label: 'Demo data',
          child: Container(
            width: double.infinity,
            color: AppColors.warnSurface,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Row(
              children: [
                Icon(Icons.science_outlined, size: 18, color: Color(0xFF3A2A00)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'DEMO DATA: synthetic history for demos and ML testing, not real sales.',
                    style: TextStyle(color: Color(0xFF3A2A00), fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
