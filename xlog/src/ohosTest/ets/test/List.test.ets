import abilityTest from './Ability.test';
import publicApiTest from './PublicApi.test';
import napiBoundaryTest from './NapiBoundary.test';
import fileSystemTest from './FileSystem.test';
import rotationLifecycleTest from './RotationLifecycle.test';
import concurrencyTest from './Concurrency.test';
import encryptionTest from './Encryption.test';
import compressionTest from './Compression.test';

export default function testsuite() {
  abilityTest();
  publicApiTest();
  napiBoundaryTest();
  fileSystemTest();
  rotationLifecycleTest();
  concurrencyTest();
  encryptionTest();
  compressionTest();
}
