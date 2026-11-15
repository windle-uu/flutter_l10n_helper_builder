import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:build/build.dart';
import 'package:l10n_helper_builder/src/builder.dart';
import 'package:test/test.dart';

/// Path of the shipped template, relative to the package root.
const _templatePath = 'lib/src/template/localizations_helper.mustache';

/// Minimal [BuildStep] that serves the input asset and the mustache template,
/// and records writes.
class _FakeBuildStep implements BuildStep {
  _FakeBuildStep(this.inputId, this.content);

  @override
  final AssetId inputId;

  final String content;
  final Map<AssetId, String> outputs = {};

  /// Set when the builder asked for the template asset.
  AssetId? templateRead;

  @override
  Future<String> readAsString(AssetId id, {Encoding encoding = utf8}) async {
    if (id == inputId) {
      return content;
    }
    if (id.package == 'l10n_helper_builder' && id.path == _templatePath) {
      templateRead = id;
      return File(_templatePath).readAsString();
    }
    throw AssetNotFoundException(id);
  }

  @override
  Future<void> writeAsString(
    AssetId id,
    FutureOr<String> contents, {
    Encoding encoding = utf8,
  }) async {
    outputs[id] = await contents;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not supported.');
}

final _asset = AssetId('my_app', 'lib/l10n/app_localizations.dart');

/// Mimics the output of `flutter gen-l10n`.
String _genL10nSource({required bool nullableGetter}) {
  final returnType = nullableGetter ? 'AppLocalizations?' : 'AppLocalizations';
  return '''
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' as intl;

class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static $returnType of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  String get hello => 'Hello';

  String greeting(Object name) {
    return 'Hello \$name';
  }

  String multi(Object first, Object second) => '\$first \$second';

  String named(Object value, {Object? locale}) => '\$value \$locale';

  String plain() => 'plain';
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale.toString()));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}
''';
}

Future<_FakeBuildStep> _runStep(AssetId inputId, String content) async {
  final step = _FakeBuildStep(inputId, content);
  await L10nHelperBuilder().build(step);
  return step;
}

Future<String?> _run(String content) async {
  final step = await _runStep(_asset, content);
  return step.outputs[_asset.changeExtension('.helper.dart')];
}

void main() {
  test('targets the localizations class through the delegate', () async {
    final output = await _run(_genL10nSource(nullableGetter: true));

    expect(output, isNotNull);
    expect(output, contains("import 'app_localizations.dart';"));
    expect(
      output,
      contains('extension AppLocalizationsHelper on AppLocalizations'),
    );
    expect(output, contains("case 'hello':"));
    expect(output, contains("case 'greeting':"));
    expect(output, contains('AppLocalizations.supportedLocales'));
    expect(output, isNot(contains('isSupported')));
    expect(output, isNot(contains('_AppLocalizationsDelegate')));
  });

  test('renders through the shipped mustache template', () async {
    final step = await _runStep(_asset, _genL10nSource(nullableGetter: true));

    expect(step.templateRead, isNotNull);
    expect(step.templateRead!.package, 'l10n_helper_builder');
    expect(step.templateRead!.path, _templatePath);
  });

  test('passes positional and named arguments through', () async {
    final output = await _run(_genL10nSource(nullableGetter: true));

    expect(
      output,
      contains("assert(args.length >= 2, 'Not enough parameters.');"),
    );
    expect(
      output,
      contains('return multi(args[0] as Object, args[1] as Object);'),
    );
    expect(
      output,
      contains('return named(args[0] as Object, locale: args[1] as Object?);'),
    );
    // A message without placeholders must not require arguments.
    expect(output, contains(RegExp(r"case 'plain':\s*return plain\(\);")));
  });

  test('derives the getter nullability from the of() lookup', () async {
    final nullable = await _run(_genL10nSource(nullableGetter: true));
    expect(nullable, contains('String? getTranslation'));

    final nonNullable = await _run(_genL10nSource(nullableGetter: false));
    expect(nonNullable, isNot(contains('String? getTranslation')));
    expect(nonNullable, contains('String getTranslation'));
  });

  test('ignores unrelated libraries', () async {
    final step = await _runStep(
      AssetId('my_app', 'lib/other.dart'),
      'class Foo { String get bar => "bar"; }',
    );

    expect(step.outputs, isEmpty);
    // The template is only read once a match is found.
    expect(step.templateRead, isNull);
  });

  test('skips already generated helpers', () async {
    final step = await _runStep(
      AssetId('my_app', 'lib/l10n/app_localizations.helper.dart'),
      _genL10nSource(nullableGetter: true),
    );

    expect(step.outputs, isEmpty);
    expect(step.templateRead, isNull);
  });
}
