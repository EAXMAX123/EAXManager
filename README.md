# EAX本子下载器

EAX本子下载器是一款支持 Android 和 Windows 的本子下载器，提供漫画搜索、下载与本地阅读。软件内显示为「EAX管理器」。Android 版为 **v2.1.0（build 60）**，Windows x64 版为 **v2.1.0（build 17）**。

[下载 Android v2.1.0](https://github.com/EAXMAX123/eam-update/releases/tag/v2.1.0)

[下载 Windows v2.1.0](https://github.com/EAXMAX123/eam-update/releases/tag/win-v2.1.0)。完整解压后运行 EAXManager.exe。

## 功能

- 漫画来源包括快看、咚漫、瓜子、再漫画、漫客栈和 MangaDex 中文。公开章节支持在线阅读、按话下载和离线续读。
- 打开「发现 → 搜索 → 来源 → 仅漫画 → 完成」启用六个漫画来源，也可以单独勾选。升级保留原有选择。
- 本子来源包括JM、哔咔、EH、Pixiv、Rule34、SankakuBlack、Hitomi、绅士漫画（WNACG）
- 绅士漫画支持关键词、编号或链接搜索，整章下载后可离线阅读。重试时保留正常页面
- 官方更新下载时核对 GitHub 发布记录、文件大小和 SHA-256，Android 另核对包名、版本和签名
- 多源排行与推荐
- 作品详情、章节下载、下载队列与通知栏进度
- 本地书架、自定义分类、排序、追更
- Android 阅读器支持纵向滚动、横向从左往右或从右往左翻页、双指缩放、音量键翻页、阅读进度保存
- 本地章节打包成 PDF 分享，可选打开密码；已打包文件长期缓存，可在书架「已打包」页管理
- JM / 哔咔 / EH 账号登录与收藏
- 图片识图反查
- 浅色 / 深色主题、自定义背景
- Windows 支持纵向阅读、独立阅读窗口、键盘翻页、自适应作品列表和 PDF 另存为

## 构建

环境要求：

- Flutter 3.47.5 或兼容版本
- Dart 3.13.4 或更高版本
- Android SDK

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Windows 桌面端：

```bash
flutter build windows --release --build-name=2.1.0 --build-number=17 --dart-define=EAX_APP_VERSION=2.1.0 --dart-define=EAX_BUILD_NUMBER=17
```

## 目录

- `lib/`：应用源码
- `assets/`：图标、导航素材与群二维码
- `android/`：Android 原生工程
- `windows/`：Windows 原生工程
- `test/`：测试

## 开源范围

公开源码沿用 AGPL-3.0，包含绅士漫画、Hitomi 搜索下载和完整阅读器。正式安装包另含赞助者专属皮肤和 live2D 互动角色（18+）。公开构建不含专属素材和该角色的渲染模块。

## 说明

请仅将本项目用于学习与个人用途，并遵守所在地法律法规及内容来源网站的使用条款。
