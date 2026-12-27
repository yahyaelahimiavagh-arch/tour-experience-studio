import 'package:flutter/services.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../beta/beta_readiness.dart';
import '../beta/support_report.dart';

class BetaReadinessScreen extends StatelessWidget {
  const BetaReadinessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const readiness = BetaReadiness();
    return Scaffold(appBar: AppBar(title: const Text('Beta readiness')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        Text('Source-only · packaging blocked', style: Theme.of(context).textTheme.titleLarge),
        const Text('Automated checks do not prove that the native tour experience works on phones. These gates are not user-editable.'),
        const SizedBox(height: 12),
        for (final blocker in readiness.blockers)
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.lock_outline),
            title: Text(blocker.label), subtitle: const Text('Not verified / approved')),
        const Divider(),
        Text('Privacy controls', style: Theme.of(context).textTheme.titleMedium),
        const Text('End the active room to stop capture and sharing. Remove local route versions or audio copies from Route preparation. No recording, analytics upload or automatic support upload is implemented in this source trial. Device-level backup and production security are not verified.'),
        OutlinedButton(onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const SupportReportScreen())),
          child: const Text('Prepare privacy-safe issue summary')),
      ])));
  }
}

class SupportReportScreen extends StatefulWidget {
  const SupportReportScreen({super.key});
  @override
  State<SupportReportScreen> createState() => _SupportReportScreenState();
}
class _SupportReportScreenState extends State<SupportReportScreen> {
  SupportArea? _area;
  SupportSymptom? _symptom;
  SupportFrequency _frequency = SupportFrequency.unknown;

  SupportReport? get _report {
    final area = _area, symptom = _symptom;
    if (area == null || symptom == null) return null;
    return SupportReport(area: area, symptom: symptom, frequency: _frequency);
  }

  String _label(String name) => name.replaceAllMapped(RegExp(r'[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}');

  Future<void> _copy() async {
    final report = _report;
    if (report == null) return;
    await Clipboard.setData(ClipboardData(text: report.exportJson()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Issue summary copied, not sent')));
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(appBar: AppBar(title: const Text('Issue summary')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Select an issue category, review the exact summary, then copy it if you choose. No names, invitations, coordinates, files, logs or device identifiers are included. Do not paste private details into a public issue.'),
        const SizedBox(height: 16),
        const Text('Affected area'),
        DropdownButton<SupportArea>(isExpanded: true, value: _area, hint: const Text('Select area'),
          items: [for (final area in SupportArea.values) DropdownMenuItem(value: area, child: Text(_label(area.name)))],
          onChanged: (value) => setState(() => _area = value)),
        const SizedBox(height: 12),
        const Text('Symptom'),
        DropdownButton<SupportSymptom>(isExpanded: true, value: _symptom, hint: const Text('Select symptom'),
          items: [for (final symptom in SupportSymptom.values) DropdownMenuItem(value: symptom, child: Text(_label(symptom.name)))],
          onChanged: (value) => setState(() => _symptom = value)),
        const SizedBox(height: 12),
        const Text('Frequency'),
        DropdownButton<SupportFrequency>(isExpanded: true, value: _frequency,
          items: [for (final frequency in SupportFrequency.values) DropdownMenuItem(value: frequency, child: Text(_label(frequency.name)))],
          onChanged: (value) { if (value != null) setState(() => _frequency = value); }),
        if (report != null) ...[
          const Divider(),
          const Text('Exact clipboard contents'),
          SelectableText(report.exportJson()),
        ],
        FilledButton(onPressed: report == null ? null : _copy, child: const Text('Copy issue summary')),
        TextButton(onPressed: () => setState(() {
          _area = null; _symptom = null; _frequency = SupportFrequency.unknown;
        }), child: const Text('Clear selection')),
        const Text('This does not contact support or create a GitHub issue. A copied summary remains in the device clipboard until replaced.'),
      ])));
  }
}
