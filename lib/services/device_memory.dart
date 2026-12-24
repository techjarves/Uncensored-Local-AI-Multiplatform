import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

const _bytesPerGb = 1024 * 1024 * 1024;

/// Total memory of this device in GB, or null when it cannot be read.
double? readDeviceMemoryGb() {
  try {
    final bytes = switch (Platform.operatingSystem) {
      'android' ||
      'linux' => parseMemInfo(File('/proc/meminfo').readAsStringSync()),
      'windows' => _windowsMemory(),
      'macos' || 'ios' => _appleMemory(),
      _ => null,
    };
    return bytes == null || bytes <= 0 ? null : bytes / _bytesPerGb;
  } catch (_) {
    return null;
  }
}

/// Returns the total memory in bytes from the text of `/proc/meminfo`.
int? parseMemInfo(String text) {
  final match = RegExp(
    r'^MemTotal:\s+(\d+) kB',
    multiLine: true,
  ).firstMatch(text);
  return match == null ? null : int.parse(match.group(1)!) * 1024;
}

final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int memoryLoad;
  @Uint64()
  external int totalPhys;
  @Uint64()
  external int availPhys;
  @Uint64()
  external int totalPageFile;
  @Uint64()
  external int availPageFile;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availVirtual;
  @Uint64()
  external int availExtendedVirtual;
}

int? _windowsMemory() {
  final globalMemoryStatusEx = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<_MemoryStatusEx>),
        int Function(Pointer<_MemoryStatusEx>)
      >('GlobalMemoryStatusEx');
  final status = calloc<_MemoryStatusEx>();
  try {
    status.ref.length = sizeOf<_MemoryStatusEx>();
    return globalMemoryStatusEx(status) == 0 ? null : status.ref.totalPhys;
  } finally {
    calloc.free(status);
  }
}

int? _appleMemory() {
  final sysctlbyname = DynamicLibrary.process()
      .lookupFunction<
        Int32 Function(
          Pointer<Utf8>,
          Pointer<Void>,
          Pointer<Size>,
          Pointer<Void>,
          Size,
        ),
        int Function(
          Pointer<Utf8>,
          Pointer<Void>,
          Pointer<Size>,
          Pointer<Void>,
          int,
        )
      >('sysctlbyname');
  final name = 'hw.memsize'.toNativeUtf8();
  final value = calloc<Uint64>();
  final size = calloc<Size>()..value = sizeOf<Uint64>();
  try {
    final result = sysctlbyname(name, value.cast(), size, nullptr, 0);
    return result == 0 ? value.value : null;
  } finally {
    calloc.free(name);
    calloc.free(value);
    calloc.free(size);
  }
}
