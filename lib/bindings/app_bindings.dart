import 'package:get/get.dart';

import '../controllers/chat_controller.dart';
import '../controllers/model_controller.dart';
import '../services/chat_storage_service.dart';
import '../services/hf_catalog_service.dart';
import '../services/llm_service.dart';
import '../services/local_api_server_service.dart';
import '../services/log_service.dart';
import '../services/model_manager.dart';
import '../services/wakelock_service.dart';

/// Initial bindings — registers services and controllers with GetX DI.
/// ThemeController is registered once in `main.dart` before `runApp`.
class AppBindings extends Bindings {
  @override
  void dependencies() {
    Get.put<LogService>(LogService(), permanent: true);
    Get.put<ChatStorageService>(ChatStorageService(), permanent: true);
    Get.put<WakelockService>(WakelockService(), permanent: true);
    Get.put<ModelManager>(ModelManager(), permanent: true);
    Get.put<HfCatalogService>(HfCatalogService(), permanent: true);
    Get.put<LlmService>(LlmService(), permanent: true);
    Get.put<LocalApiServerService>(LocalApiServerService(), permanent: true);

    Get.lazyPut(() => ChatController(), fenix: true);
    Get.lazyPut(() => ModelController(), fenix: true);
  }
}
