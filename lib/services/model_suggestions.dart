import '../models/ai_model_info.dart';

/// Devices report a little less memory than they are sold with, because the
/// system keeps some for itself.
const _reportedMemoryAllowance = 1.12;

/// Phones may close apps that use much more than this share of the memory.
const _largestShareOnPhones = 0.6;

/// Whether [model] can be expected to run with [memoryGb] of memory.
bool fitsDevice(AiModelInfo model, double memoryGb, {bool isPhone = false}) {
  final memory = memoryGb * _reportedMemoryAllowance;
  if (model.minRamGb > memory) return false;
  return !isPhone || model.sizeGb <= memory * _largestShareOnPhones;
}

/// Picks the most capable model in [catalog] for each purpose that fits.
///
/// Models needing more memory are treated as more capable. When two need the
/// same, the one listed first in the catalog wins.
Map<ModelPurpose, AiModelInfo> suggestModels(
  Iterable<AiModelInfo> catalog,
  double memoryGb, {
  bool isPhone = false,
}) {
  final suggestions = <ModelPurpose, AiModelInfo>{};
  for (final purpose in ModelPurpose.values) {
    for (final model in catalog) {
      if (!model.purposes.contains(purpose)) continue;
      if (!fitsDevice(model, memoryGb, isPhone: isPhone)) continue;
      final best = suggestions[purpose];
      if (best == null || model.minRamGb > best.minRamGb) {
        suggestions[purpose] = model;
      }
    }
  }
  return suggestions;
}
