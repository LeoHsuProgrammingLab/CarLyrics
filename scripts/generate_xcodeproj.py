#!/usr/bin/env python3
"""
Generates a clean, deterministic CarLyrics.xcodeproj/project.pbxproj
with two targets:
  1. CarLyrics        (iOS App, Automatic Signing for Free Apple ID Personal Team)
  2. CarLyricsWidgets (WidgetKit + Live Activity Extension embedded in CarLyrics)
"""

import hashlib
import pathlib
import re
import sys


def pbx_id(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def generate_pbxproj(bundle_prefix: str = "com.leohsuith.carlyrics", dev_team: str = "") -> str:
    app_sources = [
        ("Shared/CarLyricsAttributes.swift", "Shared"),
        ("Shared/SharedSnapshotStore.swift", "Shared"),
        ("CarLyrics/CarLyricsApp.swift", "CarLyrics"),
        ("CarLyrics/Models/TrackInfo.swift", "Models"),
        ("CarLyrics/Models/LyricModels.swift", "Models"),
        ("CarLyrics/Services/KeychainHelper.swift", "Services"),
        ("CarLyrics/Services/SpotifyAuthManager.swift", "Services"),
        ("CarLyrics/Services/SpotifyPlayerClient.swift", "Services"),
        ("CarLyrics/Services/LocalLyricsStore.swift", "Services"),
        ("CarLyrics/Services/LyricsResolver.swift", "Services"),
        ("CarLyrics/Services/SilentAudioKeeper.swift", "Services"),
        ("CarLyrics/Services/BackgroundLocationKeeper.swift", "Services"),
        ("CarLyrics/Services/LiveActivityCoordinator.swift", "Services"),
        ("CarLyrics/Services/CarLyricsIntents.swift", "Services"),
        ("CarLyrics/Services/WiFiMonitor.swift", "Services"),
        ("CarLyrics/Engine/PlaybackSyncEngine.swift", "Engine"),
        ("CarLyrics/Views/ContentView.swift", "Views"),
        ("CarLyrics/Views/LyricsFullListView.swift", "Views"),
        ("CarLyrics/Views/CustomLyricsEditorView.swift", "Views"),
        ("CarLyrics/Views/SettingsView.swift", "Views"),
    ]

    widget_sources = [
        ("Shared/CarLyricsAttributes.swift", "Shared"),
        ("Shared/SharedSnapshotStore.swift", "Shared"),
        ("CarLyricsWidgets/CarLyricsWidgetBundle.swift", "CarLyricsWidgets"),
        ("CarLyricsWidgets/CarLyricsLiveActivity.swift", "CarLyricsWidgets"),
        ("CarLyricsWidgets/CarLyricsDashboardWidget.swift", "CarLyricsWidgets"),
    ]

    # Collect unique file references by relative path from repo root
    all_paths = {}
    for rel_path, _ in app_sources + widget_sources:
        all_paths[rel_path] = "sourcecode.swift"

    all_paths["CarLyrics/Assets.xcassets"] = "folder.assetcatalog"
    all_paths["CarLyricsWidgets/Assets.xcassets"] = "folder.assetcatalog"
    all_paths["CarLyrics/Info.plist"] = "text.plist.xml"
    all_paths["CarLyricsWidgets/Info.plist"] = "text.plist.xml"

    file_ref_ids = {p: pbx_id(f"fileref:{p}") for p in all_paths}

    app_product_ref = pbx_id("product:CarLyrics.app")
    widget_product_ref = pbx_id("product:CarLyricsWidgets.appex")

    # Build file IDs
    app_build_files = []
    for rel_path, _ in app_sources:
        bf_id = pbx_id(f"buildfile:app:{rel_path}")
        app_build_files.append((bf_id, file_ref_ids[rel_path], rel_path))

    app_asset_bf = pbx_id("buildfile:app:assets")
    widget_asset_bf = pbx_id("buildfile:widget:assets")

    widget_build_files = []
    for rel_path, _ in widget_sources:
        bf_id = pbx_id(f"buildfile:widget:{rel_path}")
        widget_build_files.append((bf_id, file_ref_ids[rel_path], rel_path))

    embed_widget_bf = pbx_id("buildfile:embed:CarLyricsWidgets.appex")

    # Frameworks for widget extension
    widgetkit_fw_ref = pbx_id("fwref:WidgetKit.framework")
    swiftui_fw_ref = pbx_id("fwref:SwiftUI.framework")
    widgetkit_bf = pbx_id("buildfile:widget:WidgetKit.framework")
    swiftui_bf = pbx_id("buildfile:widget:SwiftUI.framework")

    # Phase IDs
    app_sources_phase = pbx_id("phase:app:sources")
    app_frameworks_phase = pbx_id("phase:app:frameworks")
    app_resources_phase = pbx_id("phase:app:resources")
    app_embed_phase = pbx_id("phase:app:embed_extensions")

    widget_sources_phase = pbx_id("phase:widget:sources")
    widget_frameworks_phase = pbx_id("phase:widget:frameworks")
    widget_resources_phase = pbx_id("phase:widget:resources")

    # Targets & dependencies
    project_id = pbx_id("project:CarLyrics")
    app_target_id = pbx_id("target:CarLyrics")
    widget_target_id = pbx_id("target:CarLyricsWidgets")
    proxy_id = pbx_id("proxy:CarLyricsWidgets")
    dep_id = pbx_id("dep:CarLyrics->CarLyricsWidgets")

    # Groups
    main_group_id = pbx_id("group:main")
    shared_group_id = pbx_id("group:Shared")
    app_group_id = pbx_id("group:CarLyrics")
    models_group_id = pbx_id("group:Models")
    services_group_id = pbx_id("group:Services")
    engine_group_id = pbx_id("group:Engine")
    views_group_id = pbx_id("group:Views")
    widget_group_id = pbx_id("group:CarLyricsWidgets")
    products_group_id = pbx_id("group:Products")
    frameworks_group_id = pbx_id("group:Frameworks")

    # Config lists & configs
    proj_cfg_list = pbx_id("cfglist:project")
    proj_debug_cfg = pbx_id("cfg:project:Debug")
    proj_release_cfg = pbx_id("cfg:project:Release")

    app_cfg_list = pbx_id("cfglist:app")
    app_debug_cfg = pbx_id("cfg:app:Debug")
    app_release_cfg = pbx_id("cfg:app:Release")

    widget_cfg_list = pbx_id("cfglist:widget")
    widget_debug_cfg = pbx_id("cfg:widget:Debug")
    widget_release_cfg = pbx_id("cfg:widget:Release")

    lines = [
        "// !$*UTF8*$!",
        "{",
        "\tarchiveVersion = 1;",
        "\tclasses = {",
        "\t};",
        "\tobjectVersion = 56;",
        "\tobjects = {",
        "",
        "/* Begin PBXBuildFile section */",
    ]

    for bf_id, fref, rel_path in app_build_files:
        name = pathlib.Path(rel_path).name
        lines.append(f"\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */; }};")

    lines.append(
        f"\t\t{app_asset_bf} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids['CarLyrics/Assets.xcassets']} /* Assets.xcassets */; }};"
    )

    for bf_id, fref, rel_path in widget_build_files:
        name = pathlib.Path(rel_path).name
        lines.append(f"\t\t{bf_id} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */; }};")

    lines.append(
        f"\t\t{widget_asset_bf} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {file_ref_ids['CarLyricsWidgets/Assets.xcassets']} /* Assets.xcassets */; }};"
    )
    lines.append(
        f"\t\t{widgetkit_bf} /* WidgetKit.framework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {widgetkit_fw_ref} /* WidgetKit.framework */; }};"
    )
    lines.append(
        f"\t\t{swiftui_bf} /* SwiftUI.framework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {swiftui_fw_ref} /* SwiftUI.framework */; }};"
    )
    lines.append(
        f"\t\t{embed_widget_bf} /* CarLyricsWidgets.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {widget_product_ref} /* CarLyricsWidgets.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};"
    )

    lines += [
        "/* End PBXBuildFile section */",
        "",
        "/* Begin PBXContainerItemProxy section */",
        f"\t\t{proxy_id} /* PBXContainerItemProxy */ = {{",
        "\t\t\tisa = PBXContainerItemProxy;",
        f"\t\t\tcontainerPortal = {project_id} /* Project object */;",
        "\t\t\tproxyType = 1;",
        f"\t\t\tremoteGlobalIDString = {widget_target_id};",
        "\t\t\tremoteInfo = CarLyricsWidgets;",
        "\t\t};",
        "/* End PBXContainerItemProxy section */",
        "",
        "/* Begin PBXCopyFilesBuildPhase section */",
        f"\t\t{app_embed_phase} /* Embed Foundation Extensions */ = {{",
        "\t\t\tisa = PBXCopyFilesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        '\t\t\tdstPath = "";',
        "\t\t\tdstSubfolderSpec = 13;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{embed_widget_bf} /* CarLyricsWidgets.appex in Embed Foundation Extensions */,",
        "\t\t\t);",
        '\t\t\tname = "Embed Foundation Extensions";',
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXCopyFilesBuildPhase section */",
        "",
        "/* Begin PBXFileReference section */",
        f'\t\t{app_product_ref} /* CarLyrics.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = CarLyrics.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{widget_product_ref} /* CarLyricsWidgets.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = CarLyricsWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{widgetkit_fw_ref} /* WidgetKit.framework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = WidgetKit.framework; path = System/Library/Frameworks/WidgetKit.framework; sourceTree = SDKROOT; }};',
        f'\t\t{swiftui_fw_ref} /* SwiftUI.framework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = SwiftUI.framework; path = System/Library/Frameworks/SwiftUI.framework; sourceTree = SDKROOT; }};',
    ]

    for rel_path, ftype in sorted(all_paths.items()):
        name = pathlib.Path(rel_path).name
        fref = file_ref_ids[rel_path]
        lines.append(
            f'\t\t{fref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = "{name}"; path = "{rel_path}"; sourceTree = SOURCE_ROOT; }};'
        )

    lines += [
        "/* End PBXFileReference section */",
        "",
        "/* Begin PBXFrameworksBuildPhase section */",
        f"\t\t{app_frameworks_phase} /* Frameworks */ = {{",
        "\t\t\tisa = PBXFrameworksBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{widget_frameworks_phase} /* Frameworks */ = {{",
        "\t\t\tisa = PBXFrameworksBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{widgetkit_bf} /* WidgetKit.framework in Frameworks */,",
        f"\t\t\t\t{swiftui_bf} /* SwiftUI.framework in Frameworks */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXFrameworksBuildPhase section */",
        "",
        "/* Begin PBXGroup section */",
        f"\t\t{main_group_id} = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{shared_group_id} /* Shared */,",
        f"\t\t\t\t{app_group_id} /* CarLyrics */,",
        f"\t\t\t\t{widget_group_id} /* CarLyricsWidgets */,",
        f"\t\t\t\t{frameworks_group_id} /* Frameworks */,",
        f"\t\t\t\t{products_group_id} /* Products */,",
        "\t\t\t);",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{shared_group_id} /* Shared */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['Shared/CarLyricsAttributes.swift']} /* CarLyricsAttributes.swift */,",
        f"\t\t\t\t{file_ref_ids['Shared/SharedSnapshotStore.swift']} /* SharedSnapshotStore.swift */,",
        "\t\t\t);",
        "\t\t\tname = Shared;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{app_group_id} /* CarLyrics */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyrics/CarLyricsApp.swift']} /* CarLyricsApp.swift */,",
        f"\t\t\t\t{models_group_id} /* Models */,",
        f"\t\t\t\t{services_group_id} /* Services */,",
        f"\t\t\t\t{engine_group_id} /* Engine */,",
        f"\t\t\t\t{views_group_id} /* Views */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Assets.xcassets']} /* Assets.xcassets */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Info.plist']} /* Info.plist */,",
        "\t\t\t);",
        "\t\t\tname = CarLyrics;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{models_group_id} /* Models */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Models/TrackInfo.swift']} /* TrackInfo.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Models/LyricModels.swift']} /* LyricModels.swift */,",
        "\t\t\t);",
        "\t\t\tname = Models;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{services_group_id} /* Services */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/KeychainHelper.swift']} /* KeychainHelper.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/SpotifyAuthManager.swift']} /* SpotifyAuthManager.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/SpotifyPlayerClient.swift']} /* SpotifyPlayerClient.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/LocalLyricsStore.swift']} /* LocalLyricsStore.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/LyricsResolver.swift']} /* LyricsResolver.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/SilentAudioKeeper.swift']} /* SilentAudioKeeper.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/BackgroundLocationKeeper.swift']} /* BackgroundLocationKeeper.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/LiveActivityCoordinator.swift']} /* LiveActivityCoordinator.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/CarLyricsIntents.swift']} /* CarLyricsIntents.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Services/WiFiMonitor.swift']} /* WiFiMonitor.swift */,",
        "\t\t\t);",
        "\t\t\tname = Services;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{engine_group_id} /* Engine */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Engine/PlaybackSyncEngine.swift']} /* PlaybackSyncEngine.swift */,",
        "\t\t\t);",
        "\t\t\tname = Engine;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{views_group_id} /* Views */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Views/ContentView.swift']} /* ContentView.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Views/LyricsFullListView.swift']} /* LyricsFullListView.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Views/CustomLyricsEditorView.swift']} /* CustomLyricsEditorView.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyrics/Views/SettingsView.swift']} /* SettingsView.swift */,",
        "\t\t\t);",
        "\t\t\tname = Views;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{widget_group_id} /* CarLyricsWidgets */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{file_ref_ids['CarLyricsWidgets/CarLyricsWidgetBundle.swift']} /* CarLyricsWidgetBundle.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyricsWidgets/CarLyricsLiveActivity.swift']} /* CarLyricsLiveActivity.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyricsWidgets/CarLyricsDashboardWidget.swift']} /* CarLyricsDashboardWidget.swift */,",
        f"\t\t\t\t{file_ref_ids['CarLyricsWidgets/Assets.xcassets']} /* Assets.xcassets */,",
        f"\t\t\t\t{file_ref_ids['CarLyricsWidgets/Info.plist']} /* Info.plist */,",
        "\t\t\t);",
        "\t\t\tname = CarLyricsWidgets;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{frameworks_group_id} /* Frameworks */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{widgetkit_fw_ref} /* WidgetKit.framework */,",
        f"\t\t\t\t{swiftui_fw_ref} /* SwiftUI.framework */,",
        "\t\t\t);",
        "\t\t\tname = Frameworks;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        f"\t\t{products_group_id} /* Products */ = {{",
        "\t\t\tisa = PBXGroup;",
        "\t\t\tchildren = (",
        f"\t\t\t\t{app_product_ref} /* CarLyrics.app */,",
        f"\t\t\t\t{widget_product_ref} /* CarLyricsWidgets.appex */,",
        "\t\t\t);",
        "\t\t\tname = Products;",
        "\t\t\tsourceTree = \"<group>\";",
        "\t\t};",
        "/* End PBXGroup section */",
        "",
        "/* Begin PBXNativeTarget section */",
        f"\t\t{app_target_id} /* CarLyrics */ = {{",
        "\t\t\tisa = PBXNativeTarget;",
        f"\t\t\tbuildConfigurationList = {app_cfg_list} /* Build configuration list for PBXNativeTarget \"CarLyrics\" */;",
        "\t\t\tbuildPhases = (",
        f"\t\t\t\t{app_sources_phase} /* Sources */,",
        f"\t\t\t\t{app_frameworks_phase} /* Frameworks */,",
        f"\t\t\t\t{app_resources_phase} /* Resources */,",
        f"\t\t\t\t{app_embed_phase} /* Embed Foundation Extensions */,",
        "\t\t\t);",
        "\t\t\tbuildRules = (",
        "\t\t\t);",
        "\t\t\tdependencies = (",
        f"\t\t\t\t{dep_id} /* PBXTargetDependency */,",
        "\t\t\t);",
        "\t\t\tname = CarLyrics;",
        "\t\t\tproductName = CarLyrics;",
        f"\t\t\tproductReference = {app_product_ref} /* CarLyrics.app */;",
        '\t\t\tproductType = "com.apple.product-type.application";',
        "\t\t};",
        f"\t\t{widget_target_id} /* CarLyricsWidgets */ = {{",
        "\t\t\tisa = PBXNativeTarget;",
        f"\t\t\tbuildConfigurationList = {widget_cfg_list} /* Build configuration list for PBXNativeTarget \"CarLyricsWidgets\" */;",
        "\t\t\tbuildPhases = (",
        f"\t\t\t\t{widget_sources_phase} /* Sources */,",
        f"\t\t\t\t{widget_frameworks_phase} /* Frameworks */,",
        f"\t\t\t\t{widget_resources_phase} /* Resources */,",
        "\t\t\t);",
        "\t\t\tbuildRules = (",
        "\t\t\t);",
        "\t\t\tdependencies = (",
        "\t\t\t);",
        "\t\t\tname = CarLyricsWidgets;",
        "\t\t\tproductName = CarLyricsWidgets;",
        f"\t\t\tproductReference = {widget_product_ref} /* CarLyricsWidgets.appex */;",
        '\t\t\tproductType = "com.apple.product-type.app-extension";',
        "\t\t};",
        "/* End PBXNativeTarget section */",
        "",
        "/* Begin PBXProject section */",
        f"\t\t{project_id} /* Project object */ = {{",
        "\t\t\tisa = PBXProject;",
        "\t\t\tattributes = {",
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;",
        "\t\t\t\tLastSwiftUpdateCheck = 1600;",
        "\t\t\t\tLastUpgradeCheck = 1600;",
        "\t\t\t\tTargetAttributes = {",
        f"\t\t\t\t\t{app_target_id} = {{",
        "\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;",
        "\t\t\t\t\t};",
        f"\t\t\t\t\t{widget_target_id} = {{",
        "\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;",
        "\t\t\t\t\t};",
        "\t\t\t\t};",
        "\t\t\t};",
        f"\t\t\tbuildConfigurationList = {proj_cfg_list} /* Build configuration list for PBXProject \"CarLyrics\" */;",
        '\t\t\tcompatibilityVersion = "Xcode 14.0";',
        "\t\t\tdevelopmentRegion = en;",
        "\t\t\thasScannedForEncodings = 0;",
        "\t\t\tknownRegions = (",
        "\t\t\t\ten,",
        "\t\t\t\tBase,",
        "\t\t\t);",
        f"\t\t\tmainGroup = {main_group_id};",
        f"\t\t\tproductRefGroup = {products_group_id} /* Products */;",
        '\t\t\tprojectDirPath = "";',
        '\t\t\tprojectRoot = "";',
        "\t\t\ttargets = (",
        f"\t\t\t\t{app_target_id} /* CarLyrics */,",
        f"\t\t\t\t{widget_target_id} /* CarLyricsWidgets */,",
        "\t\t\t);",
        "\t\t};",
        "/* End PBXProject section */",
        "",
        "/* Begin PBXResourcesBuildPhase section */",
        f"\t\t{app_resources_phase} /* Resources */ = {{",
        "\t\t\tisa = PBXResourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{app_asset_bf} /* Assets.xcassets in Resources */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{widget_resources_phase} /* Resources */ = {{",
        "\t\t\tisa = PBXResourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{widget_asset_bf} /* Assets.xcassets in Resources */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXResourcesBuildPhase section */",
        "",
        "/* Begin PBXSourcesBuildPhase section */",
        f"\t\t{app_sources_phase} /* Sources */ = {{",
        "\t\t\tisa = PBXSourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
    ]

    for bf_id, _, rel_path in app_build_files:
        lines.append(f"\t\t\t\t{bf_id} /* {pathlib.Path(rel_path).name} in Sources */,")

    lines += [
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{widget_sources_phase} /* Sources */ = {{",
        "\t\t\tisa = PBXSourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
    ]

    for bf_id, _, rel_path in widget_build_files:
        lines.append(f"\t\t\t\t{bf_id} /* {pathlib.Path(rel_path).name} in Sources */,")

    lines += [
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXSourcesBuildPhase section */",
        "",
        "/* Begin PBXTargetDependency section */",
        f"\t\t{dep_id} /* PBXTargetDependency */ = {{",
        "\t\t\tisa = PBXTargetDependency;",
        f"\t\t\ttarget = {widget_target_id} /* CarLyricsWidgets */;",
        f"\t\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;",
        "\t\t};",
        "/* End PBXTargetDependency section */",
        "",
        "/* Begin XCBuildConfiguration section */",
        f"\t\t{proj_debug_cfg} /* Debug */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        "\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;",
        "\t\t\t\tCLANG_ENABLE_MODULES = YES;",
        "\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;",
        "\t\t\t\tCOPY_PHASE_STRIP = NO;",
        '\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;',
        "\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;",
        "\t\t\t\tENABLE_TESTABILITY = YES;",
        "\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;",
        "\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;",
        '\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = ("DEBUG=1", "$(inherited)");',
        "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 18.0;",
        "\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;",
        "\t\t\t\tONLY_ACTIVE_ARCH = YES;",
        "\t\t\t\tSDKROOT = iphoneos;",
        "\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;",
        "\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-Onone\";",
        "\t\t\t\tSWIFT_VERSION = 5.0;",
        "\t\t\t};",
        "\t\t\tname = Debug;",
        "\t\t};",
        f"\t\t{proj_release_cfg} /* Release */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        "\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;",
        "\t\t\t\tCLANG_ENABLE_MODULES = YES;",
        "\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;",
        "\t\t\t\tCOPY_PHASE_STRIP = NO;",
        '\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";',
        "\t\t\t\tENABLE_NS_ASSERTIONS = NO;",
        "\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;",
        "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 18.0;",
        "\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;",
        "\t\t\t\tSDKROOT = iphoneos;",
        "\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;",
        "\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";",
        "\t\t\t\tSWIFT_VERSION = 5.0;",
        "\t\t\t\tVALIDATE_PRODUCT = YES;",
        "\t\t\t};",
        "\t\t\tname = Release;",
        "\t\t};",
    ]

    for cfg_id, cfg_name in [(app_debug_cfg, "Debug"), (app_release_cfg, "Release")]:
        lines += [
            f"\t\t{cfg_id} /* {cfg_name} */ = {{",
            "\t\t\tisa = XCBuildConfiguration;",
            "\t\t\tbuildSettings = {",
            '\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;',
            '\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;',
            "\t\t\t\tCODE_SIGN_STYLE = Automatic;",
            *( [f"\t\t\t\tDEVELOPMENT_TEAM = {dev_team};"] if dev_team else [] ),
            "\t\t\t\tCURRENT_PROJECT_VERSION = 2;",
            "\t\t\t\tGENERATE_INFOPLIST_FILE = NO;",
            '\t\t\t\tINFOPLIST_FILE = CarLyrics/Info.plist;',
            "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 18.0;",
            '\t\t\t\tLD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/Frameworks");',
            "\t\t\t\tMARKETING_VERSION = 1.0;",
            f'\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "{bundle_prefix}";',
            '\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";',
            "\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;",
            '\t\t\t\tTARGETED_DEVICE_FAMILY = "1";',
            "\t\t\t};",
            f"\t\t\tname = {cfg_name};",
            "\t\t};",
        ]

    for cfg_id, cfg_name in [(widget_debug_cfg, "Debug"), (widget_release_cfg, "Release")]:
        lines += [
            f"\t\t{cfg_id} /* {cfg_name} */ = {{",
            "\t\t\tisa = XCBuildConfiguration;",
            "\t\t\tbuildSettings = {",
            "\t\t\t\tCODE_SIGN_STYLE = Automatic;",
            *( [f"\t\t\t\tDEVELOPMENT_TEAM = {dev_team};"] if dev_team else [] ),
            "\t\t\t\tCURRENT_PROJECT_VERSION = 2;",
            "\t\t\t\tGENERATE_INFOPLIST_FILE = NO;",
            '\t\t\t\tINFOPLIST_FILE = CarLyricsWidgets/Info.plist;',
            "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 18.0;",
            '\t\t\t\tLD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks");',
            "\t\t\t\tMARKETING_VERSION = 1.0;",
            f'\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "{bundle_prefix}.widgets";',
            '\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";',
            "\t\t\t\tSKIP_INSTALL = YES;",
            "\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;",
            '\t\t\t\tTARGETED_DEVICE_FAMILY = "1";',
            "\t\t\t};",
            f"\t\t\tname = {cfg_name};",
            "\t\t};",
        ]

    lines += [
        "/* End XCBuildConfiguration section */",
        "",
        "/* Begin XCConfigurationList section */",
        f"\t\t{proj_cfg_list} /* Build configuration list for PBXProject \"CarLyrics\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{proj_debug_cfg} /* Debug */,",
        f"\t\t\t\t{proj_release_cfg} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        f"\t\t{app_cfg_list} /* Build configuration list for PBXNativeTarget \"CarLyrics\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{app_debug_cfg} /* Debug */,",
        f"\t\t\t\t{app_release_cfg} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        f"\t\t{widget_cfg_list} /* Build configuration list for PBXNativeTarget \"CarLyricsWidgets\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{widget_debug_cfg} /* Debug */,",
        f"\t\t\t\t{widget_release_cfg} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        "/* End XCConfigurationList section */",
        "\t};",
        f"\trootObject = {project_id} /* Project object */;",
        "}",
        "",
    ]

    return "\n".join(lines)


def main() -> None:
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    proj_dir = repo_root / "CarLyrics.xcodeproj"
    pbx_path = proj_dir / "project.pbxproj"

    # Preserve existing DEVELOPMENT_TEAM and PRODUCT_BUNDLE_IDENTIFIER if already configured in Xcode
    existing_team = ""
    existing_prefix = "com.leohsuith.carlyrics"
    if pbx_path.exists():
        text = pbx_path.read_text(encoding="utf-8")
        team_match = re.search(r"DEVELOPMENT_TEAM\s*=\s*([A-Za-z0-9]+)\s*;", text)
        if team_match:
            existing_team = team_match.group(1)
        bundle_match = re.search(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([^";]+?)(?:\.widgets)?"?\s*;', text)
        if bundle_match:
            existing_prefix = bundle_match.group(1)

    prefix = sys.argv[1] if len(sys.argv) > 1 else existing_prefix
    dev_team = sys.argv[2] if len(sys.argv) > 2 else existing_team

    proj_dir.mkdir(parents=True, exist_ok=True)
    pbx_path.write_text(generate_pbxproj(prefix, dev_team=dev_team), encoding="utf-8")
    print(f"Generated {pbx_path} with bundle prefix '{prefix}'" + (f" and team '{dev_team}'" if dev_team else ""))


if __name__ == "__main__":
    main()
