import 'dart:async';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:build/build.dart';
import 'package:collection/collection.dart';
import 'package:dart_style/dart_style.dart';
import 'package:mustache_template/mustache_template.dart';
import 'package:path/path.dart' as p;

/// The mustache template that owns the layout of the generated file.
///
/// It is shipped inside `lib/` so the builder can read it from the asset graph
/// of the package it runs in.
final AssetId _templateId = AssetId(
  'l10n_helper_builder',
  'lib/src/template/localizations_helper.mustache',
);

class L10nHelperBuilder extends Builder {
  @override
  final Map<String, List<String>> buildExtensions = {
    '.dart': ['.helper.dart'],
  };

  @override
  FutureOr<void> build(BuildStep buildStep) async {
    // Generated helpers are `.dart` files as well, never process them again.
    if (buildStep.inputId.path.endsWith('.helper.dart')) {
      return;
    }

    final model = _buildModel(
      await buildStep.readAsString(buildStep.inputId),
      fileName: p.basename(buildStep.inputId.path),
    );
    if (model == null) {
      return;
    }

    final template = Template(
      await buildStep.readAsString(_templateId),
      name: p.basename(_templateId.path),
      // The template produces Dart source, HTML escaping would corrupt it.
      htmlEscapeValues: false,
    );

    await buildStep.writeAsString(
      buildStep.inputId.changeExtension('.helper.dart'),
      _format(template.renderString(model)),
    );
  }

  String _format(String source) =>
      DartFormatter(languageVersion: DartFormatter.latestLanguageVersion)
          .format(source);

  /// Builds the mustache context for [content], or returns `null` when the file
  /// does not declare generated localizations.
  Map<String, Object?>? _buildModel(
    String content, {
    required String fileName,
  }) {
    // Cheap prefilter, only localization related libraries are parsed further.
    if (!content.contains('Localizations')) {
      return null;
    }

    final astResult = parseString(content: content, throwIfDiagnostics: false);
    final targetClass = _findLocalizationsClass(
      astResult.unit.declarations.whereType<ClassDeclaration>(),
    );
    if (targetClass == null) {
      return null;
    }

    final methods = _translatableMembers(targetClass);
    if (methods.isEmpty) {
      return null;
    }

    final nullable = _hasNullableLookup(targetClass);
    return {
      'fileName': fileName,
      'className': targetClass.namePart.typeName.lexeme,
      'returnType': nullable ? 'String?' : 'String',
      'notFound': nullable ? 'null' : 'key',
      'cases': methods.map(_buildCase).toList(),
    };
  }

  /// Describes a single `switch` case: its key, the assertions guarding the
  /// arguments and the expression to return.
  Map<String, Object?> _buildCase(MethodDeclaration method) {
    final name = method.name.lexeme;
    if (method.isGetter) {
      return {'name': name, 'asserts': const <String>[], 'expression': name};
    }

    final params =
        method.parameters?.parameters.toList(growable: false) ??
        const <FormalParameter>[];
    final asserts = <String>[];
    if (params.length == 1) {
      asserts.add("assert(args.isNotEmpty, 'Not enough parameters.');");
    } else if (params.length > 1) {
      asserts.add(
        'assert(args.length >= ${params.length}, '
        "'Not enough parameters.');",
      );
    }

    final callArgs = <String>[];
    for (var index = 0; index < params.length; index++) {
      final param = params[index];
      final typeName = _getParamType(param);
      final cast = 'args[$index] as $typeName';
      callArgs.add(param.isNamed ? '${_getParamName(param)}: $cast' : cast);
      asserts.add(
        "assert(args[$index] is $typeName, "
        "'The parameter type is incorrect.');",
      );
    }

    return {
      'name': name,
      'asserts': asserts,
      'expression': '$name(${callArgs.join(', ')})',
    };
  }

  String _getParamName(FormalParameter p) {
    final actualParam = p is DefaultFormalParameter ? p.parameter : p;
    if (actualParam is NormalFormalParameter) {
      return actualParam.name?.lexeme ?? '';
    }
    return '';
  }

  String _getParamType(FormalParameter p) {
    final actualParam = p is DefaultFormalParameter ? p.parameter : p;
    if (actualParam is SimpleFormalParameter) {
      return actualParam.type?.toSource() ?? 'dynamic';
    }
    if (actualParam is FunctionTypedFormalParameter) {
      return actualParam.toSource();
    }
    if (actualParam is FieldFormalParameter) {
      return actualParam.type?.toSource() ?? 'dynamic';
    }

    return 'dynamic';
  }

  /// Locates the class that owns the translation getters.
  ///
  /// `flutter gen-l10n` emits a `LocalizationsDelegate<T>` next to the
  /// generated class, and `T` is that class. The delegate is used as the
  /// anchor so that `l10n.yaml` is not required, since gen-l10n options can
  /// also be passed on the command line.
  ClassDeclaration? _findLocalizationsClass(
    Iterable<ClassDeclaration> declarations,
  ) {
    final classes = declarations.toList();
    final candidates = <ClassDeclaration>[];

    void addCandidate(ClassDeclaration? candidate) {
      if (candidate != null && !candidates.contains(candidate)) {
        candidates.add(candidate);
      }
    }

    for (final classDeclaration in classes) {
      final typeArgument = _delegateTypeArgument(classDeclaration);
      if (typeArgument == null) {
        continue;
      }
      final typeName = typeArgument.name.lexeme;
      addCandidate(
        classes.firstWhereOrNull(
          (e) =>
              e.namePart.typeName.lexeme == typeName &&
              _hasStaticMember(e, 'supportedLocales'),
        ),
      );
    }

    // Fallback for handwritten files: the generated shape always declares both
    // `delegate` and `supportedLocales` statically.
    for (final classDeclaration in classes) {
      if (_hasStaticMember(classDeclaration, 'supportedLocales') &&
          _hasStaticMember(classDeclaration, 'delegate')) {
        addCandidate(classDeclaration);
      }
    }

    return candidates.firstWhereOrNull(
      (e) => _translatableMembers(e).isNotEmpty,
    );
  }

  /// Returns the `T` of the `LocalizationsDelegate<T>` supertype of [cls].
  NamedType? _delegateTypeArgument(ClassDeclaration cls) {
    final superclass = cls.extendsClause?.superclass;
    if (superclass != null) {
      final typeArgument = _localizationsTypeArgument(superclass);
      if (typeArgument != null) {
        return typeArgument;
      }
    }
    for (final type in <NamedType>[
      ...?cls.withClause?.mixinTypes,
      ...?cls.implementsClause?.interfaces,
    ]) {
      final typeArgument = _localizationsTypeArgument(type);
      if (typeArgument != null) {
        return typeArgument;
      }
    }
    return null;
  }

  NamedType? _localizationsTypeArgument(NamedType type) {
    if (type.name.lexeme != 'LocalizationsDelegate') {
      return null;
    }
    final argument = type.typeArguments?.arguments.firstOrNull;
    return argument is NamedType ? argument : null;
  }

  /// Whether [cls] declares a static field, getter or method named [name].
  bool _hasStaticMember(ClassDeclaration cls, String name) =>
      cls.body.members.any(
        (member) =>
            (member is FieldDeclaration &&
                member.isStatic &&
                member.fields.variables.any((v) => v.name.lexeme == name)) ||
            (member is MethodDeclaration &&
                member.isStatic &&
                member.name.lexeme == name),
      );

  List<MethodDeclaration> _translatableMembers(ClassDeclaration cls) => cls
      .body
      .members
      .whereType<MethodDeclaration>()
      .where((m) => m.isGetter || (!m.isGetter && !m.isSetter && !m.isStatic))
      .toList();

  /// `nullable-getter` controls the return type of the generated `of` lookup,
  /// so it is derived from the source instead of being read from `l10n.yaml`.
  bool _hasNullableLookup(ClassDeclaration cls) {
    final lookup = cls.body.members
        .whereType<MethodDeclaration>()
        .firstWhereOrNull(
          (m) => m.isStatic && !m.isGetter && m.name.lexeme == 'of',
        );
    final returnType = lookup?.returnType;
    if (returnType == null) {
      // The default value of `nullable-getter` in gen-l10n.
      return true;
    }
    return returnType.question != null;
  }
}
