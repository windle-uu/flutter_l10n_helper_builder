<!--
This README describes the package. If you publish this package to pub.dev,
this README's contents appear on the landing page for your package.

For information about how to write a good package README, see the guide for
[writing package pages](https://dart.dev/tools/pub/writing-package-pages).

For general information about developing packages, see the Dart guide for
[creating packages](https://dart.dev/tools/pub/create-packages)
and the Flutter guide for
[developing packages and plugins](https://flutter.dev/to/develop-packages).
-->

为flutter gen-l10n生成的Localizations类生成helper代码

不需要 `l10n.yaml`：builder 会解析每个 `.dart` 文件，通过
`LocalizationsDelegate<T>` 的泛型参数定位真正的翻译类 `T`（找不到时退化为
「同时声明了静态 `supportedLocales` 与 `delegate` 的类」）。

- 为 `lib/l10n/app_localizations.dart` 生成 `lib/l10n/app_localizations.helper.dart`
- 扩展与 `import` 使用的类名/文件名均从源码与输入路径推导
- `nullable-getter` 由生成的 `of()` 返回类型推导（`AppLocalizations?` → 可空）

生成的文件由 `mustache_template` 渲染
[localizations_helper.mustache](lib/src/template/localizations_helper.mustache)
得到，模板变量为 `fileName`、`className`、`returnType`、`notFound`，以及
`cases`（每项含 `name`、`asserts`、`expression`）。改动模板即可调整生成文件的
布局，无需修改 Dart 代码。
