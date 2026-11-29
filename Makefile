#
#  DYYY
#
#  Copyright (c) 2024 huami. All rights reserved.
#  Channel: @huamidev
#  Created on: 2024/10/04
#
# 本地配置文件（可选）
-include Makefile.local

TARGET = iphone:clang:latest:14.0
ARCHS = arm64 arm64e

#export THEOS=/Users/huami/theos
#export THEOS_PACKAGE_SCHEME=roothide

# 根据参数选择打包方案
ifeq ($(SCHEME),roothide)
    export THEOS_PACKAGE_SCHEME = roothide
else ifeq ($(SCHEME),rootless)
    export THEOS_PACKAGE_SCHEME = rootless
else
    unexport THEOS_PACKAGE_SCHEME
endif

# 在GitHub Actions中运行时的特殊配置
ifeq ($(GITHUB_ACTIONS),true)
    export INSTALL = 0
    export FINALPACKAGE = 1
endif

export DEBUG = 0
INSTALL_TARGET_PROCESSES = Aweme

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DYYY

DYYY_FILES = Core/DYYYConfigCache.m Core/DYYYClassRegistry.m Features/Fullscreen/DYYYFullscreenCoordinator.m Features/Comment/DYYYCommentBlurCoordinator.m Features/Fullscreen/DYYYFullscreenGeometry.m Hooks/DYYY.xm Features/Fullscreen/DYYYHooksFullscreen.xm Hooks/DYYYHooksTabBar.xm Features/Comment/DYYYHooksComment.xm Hooks/DYYYHooksProfile.xm Hooks/DYYYHooksFeed.xm Hooks/DYYYHooksMedia.xm Hooks/DYYYHooksLive.xm Settings/DYYYHooksSettings.xm Hooks/DYYYHooksGlobal.xm UI/DYYYFloatClearButton.xm UI/DYYYFloatSpeedButton.m Settings/DYYYSettings.xm Hooks/DYYYABTestHook.xm Hooks/DYYYLongPressPanel.xm Settings/DYYYSettingsHelper.m Settings/DYYYImagePickerDelegate.m Settings/DYYYBackupPickerDelegate.m Settings/DYYYSettingViewController.m UI/DYYYBottomAlertView.m UI/DYYYCustomInputView.m UI/DYYYOptionsSelectionView.m UI/DYYYIconOptionsDialogView.m UI/DYYYAboutDialogView.m UI/DYYYKeywordListView.m UI/DYYYFilterSettingsView.m UI/DYYYConfirmCloseView.m UI/DYYYToast.m Core/DYYYManager.m Core/DYYYUtils.m Core/CityManager.m Core/AWMSafeDispatchTimer.m
DYYY_FILES += Core/DYYYDownloadScheduler.m
DYYY_FILES += UI/DYYYGlassPlate.m
DYYY_FILES += Features/Comment/DYYYDetailRowPolicy.c
DYYY_FILES += Features/Comment/DYYYCommentPlaybackCoordinator.m Features/Comment/DYYYCommentPlaybackHooks.xm
DYYY_FILES += UI/DYYYFloatingButtonCoordinator.m
DYYY_FILES += Features/Login/DYYYLoginBypassManager.m Features/Login/DYYYLoginRepairHooks.m Features/Privacy/DYYYPrivacyRecordUploadGuard.m Features/Hide/DYYYHideMessageAndMinePageHooks.m Features/Hide/DYYYExactInteractionCountHooks.m Features/Runtime/DYYYRuntimeHookInstaller.m UI/DYYYFeatureUI.m Features/Login/DYYYLoginBypassHooks.xm Features/Privacy/DYYYPrivacyHooks.xm Hooks/DYYYFeatureHooks.xm
# 本地修复：进度条黑线（独立文件，同步上游时只需保留本行）
DYYY_FILES += Hooks/DYYYProgressUnderlineFix.xm Diagnostics/DYYYDiagnosticsCore.m Diagnostics/DYYYDiagnosticsCapture.m Diagnostics/DYYYDiagnosticsExport.m Diagnostics/DYYYDiagnosticsOverlay.m Diagnostics/DYYYDiagnosticsCompat.m
# 运行时探针：定位 40.9 头像保存新链路（测完可在设置页关闭）
# 只升级抓真 bug 的两项：返回类型不匹配、隐式函数声明。
# 不加 -Werror=objc-method-access：Logos 的 %new 跨文件天然缺可见声明，
# 那项告警在拆分后会持续误报，是制造 friction 而不是消除成本。
DYYY_CFLAGS = -fobjc-arc -w -Werror=return-type -Werror=implicit-function-declaration -ICore -IFeatures -IFeatures/Fullscreen -IFeatures/Comment -IFeatures/Privacy -IFeatures/Login -IFeatures/Hide -IFeatures/Runtime -IUI -ISettings -IHooks -IDiagnostics
DYYY_LDFLAGS = -weak_framework AVFAudio -lz
DYYY_FRAMEWORKS = CoreAudio
CXXFLAGS += -std=c++11
CCFLAGS += -std=c++11
DYYY_LOGOS_DEFAULT_GENERATOR = internal

export THEOS_STRICT_LOGOS=0
export ERROR_ON_WARNINGS=0
export LOGOS_DEFAULT_GENERATOR=internal

# 构建标识注入：诊断包用于区分"哪次构建"
# CI 里 GIT_COMMIT / GITHUB_REF_NAME 由 Actions 提供；本地构建为 dev/local
DYYY_BUILD_COMMIT ?= $(if $(GITHUB_SHA),$(shell echo $(GITHUB_SHA) | cut -c1-7),dev)
DYYY_BUILD_BRANCH ?= $(if $(GITHUB_REF_NAME),$(GITHUB_REF_NAME),local)
DYYY_BUILD_TIME ?= $(shell date -u +"%Y%m%d-%H%M")
export DYYY_BUILD_COMMIT DYYY_BUILD_BRANCH DYYY_BUILD_TIME

include $(THEOS_MAKE_PATH)/tweak.mk

ifeq ($(shell whoami),huami)
    THEOS_DEVICE_IP = 192.168.31.227
else
    THEOS_DEVICE_IP = 192.168.15.201
endif
THEOS_DEVICE_PORT = 22

# 清理 packages 目录
clean::
	@echo -e "\033[31m==>\033[0m Cleaning packages…"
	@rm -rf .theos packages

# 编译并自动安装
after-package::
	@echo -e "\033[32m==>\033[0m Packaging complete."
	@if [ "$(GITHUB_ACTIONS)" != "true" ] && [ "$(INSTALL)" = "1" ]; then \
        DEB_FILE=$$(ls -t packages/*.deb | head -1); \
        PACKAGE_NAME=$$(basename "$$DEB_FILE" | cut -d'_' -f1); \
        echo -e "\033[34m==>\033[0m Installing $$PACKAGE_NAME to device…"; \
        ssh root@$(THEOS_DEVICE_IP) "rm -rf /tmp/$${PACKAGE_NAME}.deb"; \
        scp "$$DEB_FILE" root@$(THEOS_DEVICE_IP):/tmp/$${PACKAGE_NAME}.deb; \
        ssh root@$(THEOS_DEVICE_IP) "dpkg -i --force-overwrite /tmp/$${PACKAGE_NAME}.deb && rm -f /tmp/$${PACKAGE_NAME}.deb"; \
	else \
        echo -e "\033[33m==>\033[0m Skipping installation (GitHub Actions environment or INSTALL!=1)"; \
	fi
