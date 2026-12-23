#include "NapiValidation.h"

#include <iostream>
#include <string>

namespace {

int failures = 0;

void Check(bool condition, const char* name) {
    if (!condition) {
        std::cerr << "FAIL: " << name << std::endl;
        ++failures;
    }
}

std::string ChinesePrefix(int characters) {
    std::string value;
    for (int i = 0; i < characters; ++i) {
        value.append("\xE4\xB8\xAD");
    }
    return value;
}

}  // namespace

int main() {
    using napi_validation::IsValidAppenderMode;
    using napi_validation::IsValidCacheDir;
    using napi_validation::IsValidCompressLevel;
    using napi_validation::IsValidCompressMode;
    using napi_validation::IsValidLogDir;
    using napi_validation::IsValidLogLevel;
    using napi_validation::IsValidNamePrefix;
    using napi_validation::IsValidWriteLevel;

    Check(IsValidWriteLevel(0), "write level 0");
    Check(IsValidWriteLevel(5), "write level 5");
    Check(!IsValidWriteLevel(-1), "negative write level");
    Check(!IsValidWriteLevel(6), "none is not a writable level");
    Check(IsValidLogLevel(0), "log level all");
    Check(IsValidLogLevel(6), "log level none");
    Check(!IsValidLogLevel(-1), "negative log level");
    Check(!IsValidLogLevel(7), "log level above none");

    Check(IsValidAppenderMode(0), "async mode");
    Check(IsValidAppenderMode(1), "sync mode");
    Check(!IsValidAppenderMode(-1), "negative mode");
    Check(!IsValidAppenderMode(2), "mode above sync");

    Check(IsValidCompressMode(0), "zlib mode");
    Check(IsValidCompressMode(1), "zstd mode");
    Check(!IsValidCompressMode(2), "invalid compress mode");
    Check(IsValidCompressLevel(1), "minimum compress level");
    Check(IsValidCompressLevel(9), "maximum compress level");
    Check(!IsValidCompressLevel(0), "zero compress level");
    Check(!IsValidCompressLevel(10), "compress level above nine");

    Check(IsValidNamePrefix("safe-prefix_1"), "safe prefix");
    Check(IsValidNamePrefix(std::string("abc") + '\0' + "def") == false, "NUL prefix");
    Check(!IsValidNamePrefix("../escape"), "parent traversal prefix");
    Check(!IsValidNamePrefix("a/b"), "slash in prefix");
    Check(!IsValidNamePrefix("a\\b"), "backslash in prefix");
    Check(!IsValidNamePrefix(std::string("a") + '\n' + "b"), "newline in prefix");
    Check(!IsValidNamePrefix(std::string("a") + char{127} + "b"), "DEL in prefix");
    Check(!IsValidNamePrefix(""), "empty prefix");
    Check(IsValidNamePrefix(std::string(128, 'a')), "128-byte prefix");
    Check(!IsValidNamePrefix(std::string(129, 'a')), "129-byte prefix");
    Check(IsValidNamePrefix(ChinesePrefix(42)), "126-byte UTF-8 prefix");
    Check(!IsValidNamePrefix(ChinesePrefix(43)), "129-byte UTF-8 prefix");

    Check(IsValidLogDir("/tmp/xlog"), "absolute log dir");
    Check(!IsValidLogDir(""), "empty log dir");
    Check(!IsValidLogDir(std::string("/tmp") + '\0' + "/xlog"), "NUL log dir");
    Check(IsValidLogDir(std::string(360, 'a')), "360-byte log dir");
    Check(!IsValidLogDir(std::string(361, 'a')), "361-byte log dir");
    Check(IsValidCacheDir(""), "empty cache dir");
    Check(IsValidCacheDir(std::string(360, 'a')), "360-byte cache dir");
    Check(!IsValidCacheDir(std::string(361, 'a')), "361-byte cache dir");
    Check(!IsValidCacheDir(std::string("cache") + '\0' + "xlog"), "NUL cache dir");

    if (failures != 0) {
        std::cerr << failures << " native validation checks failed" << std::endl;
        return 1;
    }
    std::cout << "native validation checks passed" << std::endl;
    return 0;
}
