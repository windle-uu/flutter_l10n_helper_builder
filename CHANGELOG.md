## 1.0.0

- Initial version.

## 1.0.1

- 不再读取 `l10n.yaml`，改为通过 `LocalizationsDelegate<T>` 定位翻译类，
  兼容用命令行参数运行 `gen-l10n`、没有 `l10n.yaml` 的工程。
- `nullable-getter` 由生成代码中 `of()` 的返回类型推导。
- 跳过已生成的 `*.helper.dart`，避免二次处理。
- 生成内容改由 `mustache_template` 渲染
  `lib/src/template/localizations_helper.mustache`，不再用字符串拼接。
- 无占位符的消息方法不再生成 `assert(args.isNotEmpty, ...)`。
