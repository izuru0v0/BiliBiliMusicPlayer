# Linux 与 iOS

## Linux

下载 Linux 包后解压，在解压目录运行：

    ./bilimusic.sh

Ubuntu / Debian 可以先安装依赖：

    sudo apt install openjdk-17-jre ffmpeg fonts-noto-cjk libsecret-tools

运行 ./install.sh 可加入应用菜单。音乐库和设置保存在 ~/.bilimusic。
登录凭据通过 Secret Service 保存在系统密钥环中。没有密钥环时仍可使用当前登录会话。

从源码打包：

    bash ./gradlew :desktopApp:linuxDist

输出目录为 desktopApp/build/distributions。当前附带的可运行包使用 JVM，
需要安装对应系统架构的 Java 和 FFmpeg。Linux 桌面、透明歌词和密钥环需要实机验证。

## iOS

需要 Mac、Xcode、JDK 21 和 XcodeGen。支持 iOS 16 及以上。
Windows 无法生成可安装的 iOS 应用。

安装开发依赖：

    brew install openjdk@21 xcodegen
    export JAVA_HOME="$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home"
    export PATH="$JAVA_HOME/bin:$PATH"

在项目目录执行：

    cd iosApp
    xcodegen generate
    open BiliMusic.xcodeproj

在 Xcode 中选择 BiliMusic 和 iPhone 模拟器，点击运行。真机运行需要在
Signing & Capabilities 中选择自己的 Team，并修改 Bundle Identifier 为唯一值。

也可以在 iosApp 目录执行 bash build-simulator.sh 构建模拟器版本。
如果当前 Gradle 环境要求 Android SDK，请配置项目根目录的 local.properties 或 ANDROID_HOME。

iOS 当前实现了应用内视频搜索与分页、BV 链接播放、AVPlayer 音轨播放、分 P、
播放队列、随机与循环、进度拖动、锁屏控制、后台音频、本机收藏、最近播放和三套主题。
音轨失败时可以在应用内打开 B 站播放器。原基础版的本机收藏数据会继续读取。

iOS 的账号登录、B 站收藏夹同步、桌面歌词和心动推荐尚未迁移。
当前环境未进行 Xcode 构建、签名和真机播放验证。

参考：[Apple 后台音频](https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback) · [Kotlin/Native 支持平台](https://kotlinlang.org/docs/native-target-support.html)

## 应用图标

Windows 的 ICO 位于 desktopApp/packaging/windows/BiliMusic.ico。
使用 jpackage 打包时传入：

    --icon desktopApp/packaging/windows/BiliMusic.ico

Linux 安装脚本会复制图标并写入应用菜单入口。
Android 已配置自适应图标，iOS 已配置 AppIcon 资源目录。
手机图标需在重新构建、安装后验证。
