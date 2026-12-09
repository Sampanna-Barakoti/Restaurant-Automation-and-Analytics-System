import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';

/// Runs a user action and reports the outcome in a snackbar.
/// Returns true on success so dialogs know whether to close.
Future<bool> runAction(BuildContext context, Future<void> Function() action, {String? success}) async {
  final messenger = ScaffoldMessenger.of(context);
  final errorColor = Theme.of(context).colorScheme.error;
  try {
    await action();
    if (success != null) messenger.showSnackBar(SnackBar(content: Text(success)));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(
      content: Text(ApiException.from(e).message),
      backgroundColor: errorColor,
    ));
    return false;
  }
}

Future<bool> confirm(BuildContext context,
    {required String title, required String message, String action = 'Confirm'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
      ],
    ),
  );
  return ok ?? false;
}
