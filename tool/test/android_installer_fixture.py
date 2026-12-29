"""Synthetic SDK output for parser/command wiring tests, never release evidence."""
from contextlib import contextmanager
import struct
from unittest import mock


@contextmanager
def isolate_installer_tools():
    """Keep legacy metadata/archive tests independent of the installed SDK."""
    with mock.patch('check_android_release_contract.verify_installer_dex'), \
         mock.patch('check_android_release_contract.verify_update_provider',
                    side_effect=lambda apk, aapt, package, entries: package + '.update_provider'):
        yield


def minimal_aot(machine=183, text=b"code", rodata=b"data"):
    names = b"\0.shstrtab\0.text\0.rodata\0"
    wide = machine != 40
    header_size, stride = (64, 64) if wide else (52, 40)
    start = header_size + len(names)
    sections = [(0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
                (1, 3, 0, 0, header_size, len(names), 0, 0, 1, 0),
                (11, 1, 6, 0, start, len(text), 0, 0, 1, 0),
                (17, 1, 2, 0, start + len(text), len(rodata), 0, 0, 1, 0)]
    identity = b"\x7fELF" + bytes([2 if wide else 1, 1, 1]) + b"\0" * 9
    header = identity + struct.pack("<HHIQQQIHHHHHH" if wide else "<HHIIIIIHHHHHH",
                                    3, machine, 1, 0, 0, start + len(text) + len(rodata),
                                    0, header_size, 0, 0, stride, 4, 1)
    return header + names + text + rodata + b"".join(
        struct.pack("<IIQQQQIIQQ" if wide else "<10I", *section) for section in sections)


def installer_aot(abi='arm64-v8a'):
    return minimal_aot(machine={'armeabi-v7a': 40, 'arm64-v8a': 183, 'x86_64': 62}[abi],
                       rodata=b'\0com.follow.clash/apk_installer\0installApk\0')


def write_installer_libraries(archive, abi='arm64-v8a', *, aot=None, missing=None):
    from check_android_release_contract import CRISP_CONTRACT
    for path in CRISP_CONTRACT['web_assets']:
        archive.writestr(path, b'fixture')
    for library in ('libapp.so', 'libflutter.so', 'libclash.so', 'librust_api.so'):
        if library != missing:
            data = aot if library == 'libapp.so' and aot is not None else installer_aot(abi)
            archive.writestr(f'lib/{abi}/{library}', data)


DISASSEMBLY = """  Class descriptor  : 'Lio/flutter/plugins/GeneratedPluginRegistrant;'
      name          : 'registerWith'
      type          : '(Lio/flutter/embedding/engine/FlutterEngine;)V'
      access        : 0x0009 (PUBLIC STATIC)
      registers     : 4
      ins           : 1
000312: 5430 0100                              |0000: iget-object v0, v3, Lio/flutter/embedding/engine/FlutterEngine;.a:Lio/flutter/embedding/engine/plugins/PluginRegistry; // field@0001
000316: 0000                                   |0002: nop
000318: 2201 1200                              |0003: new-instance v1, La/b; // type@0012
00031c: 7010 0100 0100                         |0005: invoke-direct {v1}, La/b;.<init>:()V // method@0001
000322: 7220 0300 1000                         |0008: invoke-interface {v0, v1}, Lio/flutter/embedding/engine/plugins/PluginRegistry;.add:(Lio/flutter/embedding/engine/plugins/FlutterPlugin;)V // method@0003
000328: 2201 1300                              |000b: new-instance v1, La/c; // type@0013
00032c: 7010 0200 0100                         |000d: invoke-direct {v1}, La/c;.<init>:()V // method@0002
000332: 7220 0300 1000                         |0010: invoke-interface {v0, v1}, Lio/flutter/embedding/engine/plugins/PluginRegistry;.add:(Lio/flutter/embedding/engine/plugins/FlutterPlugin;)V // method@0003
000338: 1a01 1000                              |0013: const-string v1, "Error registering ApkInstallerPlugin" // string@0010
00033c: 0e00                                   |0015: return-void
  Class descriptor  : 'Lcom/follow/clash/xboard/UpdateFileProvider;'
Processing 'classes2.dex'...
  Class descriptor  : 'La/b;'
  Interfaces        -
    #0              : 'Lio/flutter/embedding/engine/plugins/FlutterPlugin;'
    #1              : 'Lio/flutter/plugin/common/MethodChannel$MethodCallHandler;'
  Direct methods    -
      name          : 'installApk'
      type          : '(Ljava/lang/String;)V'
      access        : 0x0012 (PRIVATE FINAL)
      registers     : 4
      ins           : 2
00062c: 3800 0600                              |0000: if-eqz v0, 0006 // +0006
000630: 6e20 0900 1000                         |0002: invoke-virtual {v0, v1}, Landroid/content/Context;.startActivity:(Landroid/content/Intent;)V // method@0009
000636: 0e00                                   |0005: return-void
000638: 2701                                   |0006: throw v1
  Virtual methods   -
      name          : 'onAttachedToEngine'
      type          : '(Lio/flutter/embedding/engine/plugins/FlutterPlugin$FlutterPluginBinding;)V'
      access        : 0x0001 (PUBLIC)
      registers     : 5
      ins           : 2
00063c: 2200 2300                              |0000: new-instance v0, Lio/flutter/plugin/common/MethodChannel; // type@0023
000640: 1b01 0000 0100                         |0000: const-string/jumbo v1, "com.follow.clash/apk_installer" // string@00010000
000646: 7030 0500 2001                         |0003: invoke-direct {v0, v2, v1}, Lio/flutter/plugin/common/MethodChannel;.<init>:(Lio/flutter/plugin/common/BinaryMessenger;Ljava/lang/String;)V // method@0005
00064c: 5b30 0100                              |0006: iput-object v0, v3, La/b;.channel:Lio/flutter/plugin/common/MethodChannel; // field@0001
000650: 5431 0100                              |0008: iget-object v1, v3, La/b;.channel:Lio/flutter/plugin/common/MethodChannel; // field@0001
000654: 3801 0500                              |000a: if-eqz v1, 000f // +0005
000658: 6e20 0600 3100                         |000c: invoke-virtual {v1, v3}, Lio/flutter/plugin/common/MethodChannel;.setMethodCallHandler:(Lio/flutter/plugin/common/MethodChannel$MethodCallHandler;)V // method@0006
00065e: 0e00                                   |000f: return-void
      name          : 'onMethodCall'
      type          : '(Lio/flutter/plugin/common/MethodCall;Lio/flutter/plugin/common/MethodChannel$Result;)V'
      access        : 0x0001 (PUBLIC)
      registers     : 5
      ins           : 3
000666: 5431 0200                              |0000: iget-object v1, v3, Lio/flutter/plugin/common/MethodCall;.method:Ljava/lang/String; // field@0002
00066a: 1a00 0200                              |0002: const-string v0, "installApk" // string@0002
00066e: 6e20 0700 1000                         |0004: invoke-virtual {v0, v1}, Ljava/lang/String;.equals:(Ljava/lang/Object;)Z // method@0007
000674: 0a01                                   |0007: move-result v1
000676: 3901 0600                              |0008: if-nez v1, 000e // +0006
00067a: 7210 0800 0400                         |000a: invoke-interface {v4}, Lio/flutter/plugin/common/MethodChannel$Result;.notImplemented:()V // method@0008
000680: 0e00                                   |000d: return-void
000682: 1a00 0300                              |000e: const-string v0, "path" // string@0003
000686: 6e20 0a00 0300                         |0010: invoke-virtual {v3, v0}, Lio/flutter/plugin/common/MethodCall;.argument:(Ljava/lang/String;)Ljava/lang/Object; // method@000a
00068c: 0c03                                   |0013: move-result-object v3
00068e: 1f03 0400                              |0014: check-cast v3, Ljava/lang/String; // type@0004
000692: 3803 0b00                              |0016: if-eqz v3, 0021 // +000b
000696: 7020 0b00 3200                         |0018: invoke-direct {v2, v3}, La/b;.installApk:(Ljava/lang/String;)V // method@000b
00069c: 6200 0500                              |001b: sget-object v0, Ljava/lang/Boolean;.TRUE:Ljava/lang/Boolean; // field@0005
0006a0: 7220 0c00 0400                         |001d: invoke-interface {v4, v0}, Lio/flutter/plugin/common/MethodChannel$Result;.success:(Ljava/lang/Object;)V // method@000c
0006a6: 0e00                                   |0020: return-void
0006a8: 0e00                                   |0021: return-void
"""

# Like the independently compiled D8 counterexample: a registered FlutterPlugin
# creates a plain Channel and compares "installApk", but never binds a handler.
UNBOUND = DISASSEMBLY.split('  Interfaces        -')[0] + """  Interfaces        -
    #0              : 'Lio/flutter/embedding/engine/plugins/FlutterPlugin;'
      name          : 'attach'
      type          : '(Ljava/lang/Object;)Ljava/lang/Object;'
      access        : 0x0001 (PUBLIC)
000350: 2200 0200                              |0000: new-instance v0, Lio/flutter/plugins/Channel; // type@0002
000354: 1a01 0200                              |0002: const-string v1, "com.follow.clash/apk_installer" // string@0002
000358: 7030 0100 2001                         |0004: invoke-direct {v0, v2, v1}, Lio/flutter/plugins/Channel;.<init>:(Ljava/lang/Object;Ljava/lang/String;)V // method@0001
      name          : 'call'
      type          : '(Ljava/lang/String;)Z'
      access        : 0x0001 (PUBLIC)
000376: 1a00 0300                              |0000: const-string v0, "installApk" // string@0003
00037a: 6e20 0700 1000                         |0002: invoke-virtual {v0, v1}, Ljava/lang/String;.equals:(Ljava/lang/Object;)Z // method@0007
"""

PATHS = """E: paths (line=2)
  E: external-cache-path (line=4)
    A: name="update" (Raw: "update")
    A: path="update/" (Raw: "update/")
  E: cache-path (line=5)
    A: name="internal_update"
    A: path="update/"
"""


def installer_outputs(package):
    return {
        'AndroidManifest.xml': f"""N: android=http://schemas.android.com/apk/res/android
  E: manifest (line=1)
    A: package="{package}" (Raw: "{package}")
    E: uses-permission (line=3)
      A: android:name(0x01010003)="android.permission.REQUEST_INSTALL_PACKAGES"
    E: application (line=4)
      E: provider (line=5)
        A: android:name(0x01010003)="com.follow.clash.xboard.UpdateFileProvider"
        A: android:authorities(0x01010018)="{package}.update_provider"
        A: android:exported(0x01010010)=(type 0x12)0x0
        A: android:grantUriPermissions(0x0101001b)=(type 0x12)0xffffffff
        E: meta-data (line=10)
          A: android:name(0x01010003)="android.support.FILE_PROVIDER_PATHS"
          A: android:resource(0x01010025)=@0x7f130001
""",
        'resources.arsc': f"""      config (default) flags=0x02 [offset16]:
        resource 0x7f130001 {package}:xml/a: t=0x03 d=0x00002c5a (s=0x0008 r=0x00)
          (string8) "res/a.xml"
""",
        'res/a.xml': PATHS,
    }
