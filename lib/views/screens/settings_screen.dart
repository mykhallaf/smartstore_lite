import '../../core/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/errors/app_exceptions.dart';
import '../../core/theme/theme_provider.dart';
import '../../core/utils/validators.dart';
import '../../services/notification_service.dart';
import '../../services/voice_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../widgets/profile_card.dart';
import '../../core/theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _thresholdController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final vm = context.read<SettingsViewModel>();
      await vm.loadSettings();
      if (mounted) {
        _thresholdController.text = vm.defaultLowStockThreshold.toString();
      }
    });
  }

  @override
  void dispose() {
    _thresholdController.dispose();
    super.dispose();
  }

  /// Runs a ViewModel action and shows a SnackBar on failure (e.g. a Staff
  /// user hitting a manager-only check, or a location still in use).
  Future<bool> _guard(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) {
        final message = e is AppException
            ? e.message
            : 'Action failed. The location may still be used by stock records.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      return false;
    }
  }

  Future<void> _showAddLocationDialog() async {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final addressController = TextEditingController();
    String selectedType = 'store';

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Add Store or Warehouse'),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Location Name',
                        hintText: 'e.g. Nasr City Branch',
                      ),
                      validator: (v) =>
                          Validators.validateRequiredText(v, 'Location name'),
                    ),
                    SizedBox(height: context.spacing.md),
                    DropdownButtonFormField<String>(
                      initialValue: selectedType,
                      decoration: const InputDecoration(
                        labelText: 'Location Type',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'store', child: Text('Store')),
                        DropdownMenuItem(
                          value: 'warehouse',
                          child: Text('Warehouse'),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedType = val);
                        }
                      },
                    ),
                    SizedBox(height: context.spacing.md),
                    TextFormField(
                      controller: addressController,
                      decoration: const InputDecoration(
                        labelText: 'Address (Optional)',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (!formKey.currentState!.validate()) return;
                    final saved = await _guard(
                      () => this.context.read<SettingsViewModel>().addLocation(
                            name: nameController.text,
                            type: selectedType,
                            address: addressController.text,
                          ),
                    );
                    if (saved && dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final settingsVm = context.watch<SettingsViewModel>();
    final voiceService = context.watch<VoiceService>();
    final notificationService = context.read<NotificationService>();
    final auth = context.watch<AuthViewModel>();
    final canManage = auth.isManager;
    final strings = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.settingsTitle),
      ),
      body: settingsVm.isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.all(context.spacing.md),
              children: [
                if (auth.currentUser != null) ...[
                  Text(
                    'Profile',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SizedBox(height: context.spacing.sm),
                  ProfileCard(
                    user: auth.currentUser!,
                    isOfflineSession: auth.isOfflineSession,
                    // The router sends a signed-out user to the login screen.
                    onSignOut: auth.signOut,
                  ),
                  SizedBox(height: context.spacing.lg),
                ],
                Text(
                  strings.appearanceAndLanguage,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SizedBox(height: context.spacing.sm),
                Card(
                  child: Padding(
                    padding: EdgeInsets.all(context.spacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(strings.themeMode),
                        SizedBox(height: context.spacing.sm),
                        SegmentedButton<ThemeMode>(
                          segments: [
                            ButtonSegment(
                              value: ThemeMode.system,
                              label: Text(strings.themeSystem),
                              icon: const Icon(Icons.brightness_auto),
                            ),
                            ButtonSegment(
                              value: ThemeMode.light,
                              label: Text(strings.themeLight),
                              icon: const Icon(Icons.light_mode),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              label: Text(strings.themeDark),
                              icon: const Icon(Icons.dark_mode),
                            ),
                          ],
                          selected: {themeProvider.themeMode},
                          onSelectionChanged: (selection) {
                            themeProvider.setThemeMode(selection.first);
                          },
                        ),
                        SizedBox(height: context.spacing.md),
                        DropdownButtonFormField<String>(
                          initialValue: settingsVm.languageCode,
                          decoration: InputDecoration(
                            labelText: strings.appLanguage,
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'en',
                              child: Text('English'),
                            ),
                            DropdownMenuItem(
                              value: 'ar',
                              child: Text('Arabic (العربية)'),
                            ),
                          ],
                          onChanged: (code) {
                            if (code != null) {
                              settingsVm.setLanguageCode(code);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: context.spacing.lg),
                Text(
                  'Inventory Thresholds & Notifications',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SizedBox(height: context.spacing.sm),
                Card(
                  child: Padding(
                    padding: EdgeInsets.all(context.spacing.md),
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable Stock & Sync Alerts'),
                          subtitle: const Text(
                            'Notify when items drop below minimum stock',
                          ),
                          value: settingsVm.notificationsEnabled,
                          onChanged: settingsVm.setNotificationsEnabled,
                        ),
                        SizedBox(height: context.spacing.md),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _thresholdController,
                                enabled: canManage,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Default Low-Stock Threshold',
                                  helperText:
                                      canManage ? null : 'Managers only',
                                ),
                              ),
                            ),
                            SizedBox(width: context.spacing.md),
                            SizedBox(
                              width: 100,
                              child: FilledButton(
                                onPressed: !canManage
                                    ? null
                                    : () async {
                                  final parsed = int.tryParse(
                                    _thresholdController.text.trim(),
                                  );
                                  if (parsed != null && parsed > 0) {
                                    final ok = await _guard(
                                      () => settingsVm
                                          .setDefaultLowStockThreshold(parsed),
                                    );
                                    if (ok && context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text('Threshold updated'),
                                        ),
                                      );
                                    }
                                  }
                                },
                                child: const Text('Save'),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: context.spacing.md),
                        OutlinedButton.icon(
                          onPressed: () {
                            notificationService.showLowStockAlert(
                              barcode: '6223001361029',
                              productName: 'Juhayna Full Cream Milk 1L',
                              currentStock: 2,
                              threshold: settingsVm.defaultLowStockThreshold,
                            );
                          },
                          icon: const Icon(Icons.notifications_active_outlined),
                          label: const Text('Send Test Low-Stock Notification'),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: context.spacing.lg),
                Text(
                  'Voice Assistant (TTS & STT)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SizedBox(height: context.spacing.sm),
                Card(
                  child: Padding(
                    padding: EdgeInsets.all(context.spacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Status: ${voiceService.statusMessage}'),
                        if (voiceService.lastTranscript.isNotEmpty) ...[
                          SizedBox(height: context.spacing.xs),
                          Text('Transcript: "${voiceService.lastTranscript}"'),
                        ],
                        SizedBox(height: context.spacing.md),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () {
                                  voiceService.speak(
                                    'SmartStore Lite voice assistant is active. All inventory locations are synced.',
                                  );
                                },
                                icon: const Icon(Icons.volume_up),
                                label: const Text('Test TTS'),
                              ),
                            ),
                            SizedBox(width: context.spacing.md),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  if (voiceService.isListening) {
                                    voiceService.stopListening();
                                  } else {
                                    voiceService.startListening(
                                      onCommandParsed: (cmd) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Voice Command -> Action: ${cmd.action}, Query: "${cmd.query}"',
                                            ),
                                          ),
                                        );
                                      },
                                    );
                                  }
                                },
                                icon: Icon(
                                  voiceService.isListening
                                      ? Icons.mic_off
                                      : Icons.mic,
                                ),
                                label: Text(
                                  voiceService.isListening
                                      ? 'Stop Mic'
                                      : 'Test STT',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: context.spacing.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Store & Warehouse Locations',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (canManage)
                      TextButton.icon(
                        onPressed: _showAddLocationDialog,
                        icon: const Icon(Icons.add),
                        label: const Text('Add'),
                      ),
                  ],
                ),
                SizedBox(height: context.spacing.sm),
                ...settingsVm.locations.map(
                  (loc) => Card(
                    child: ListTile(
                      leading: Icon(
                        loc.type == 'warehouse'
                            ? Icons.warehouse_outlined
                            : Icons.storefront_outlined,
                      ),
                      title: Text(loc.name),
                      subtitle: Text(
                        loc.address.isEmpty
                            ? loc.type.toUpperCase()
                            : '${loc.type.toUpperCase()} • ${loc.address}',
                      ),
                      trailing: loc.id == 'loc_store_main' ||
                              loc.id == 'loc_warehouse_1'
                          ? const Chip(label: Text('Default'))
                          : !canManage
                              ? null
                              : IconButton(
                                  tooltip: 'Delete location',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _guard(
                                    () => settingsVm.removeLocation(loc.id),
                                  ),
                                ),
                    ),
                  ),
                ),
                if (auth.currentUser != null && settingsVm.locations.isNotEmpty) ...[
                  SizedBox(height: context.spacing.md),
                  DropdownButtonFormField<String>(
                    initialValue: settingsVm.defaultLocationId,
                    decoration: const InputDecoration(
                      labelText: 'My Location (Incoming Transfer Alerts)',
                      helperText:
                          'You will be notified when stock is transferred here.',
                    ),
                    items: settingsVm.locations
                        .map(
                          (location) => DropdownMenuItem<String>(
                            value: location.id,
                            child: Text(location.name),
                          ),
                        )
                        .toList(),
                    onChanged: (locationId) {
                      if (locationId != null) {
                        _guard(
                          () => settingsVm.setDefaultLocationId(locationId),
                        );
                      }
                    },
                  ),
                ],
              ],
            ),
    );
  }
}
