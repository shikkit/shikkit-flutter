import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/testing/usage_reader_contract.dart';
import 'package:shikkit_reference_backend/testing/usage_store_contract.dart';

void main() {
  usageStoreContractTests(() async => MemoryUsageStore());
  usageReaderContractTests(() async => MemoryUsageStore());
}
