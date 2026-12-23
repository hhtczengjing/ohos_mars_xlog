#ifndef XLOG_NAPI_VALIDATION_H
#define XLOG_NAPI_VALIDATION_H

#include <cstddef>
#include <cstdint>
#include <string>

namespace napi_validation {

constexpr int32_t kMinLogLevel = 0;
constexpr int32_t kMaxWriteLevel = 5;
constexpr int32_t kMaxLogLevel = 6;
constexpr size_t kMaxNamePrefixBytes = 128;
constexpr size_t kMaxLogDirBytes = 360;

inline bool IsValidWriteLevel(int32_t level) {
    return level >= kMinLogLevel && level <= kMaxWriteLevel;
}

inline bool IsValidLogLevel(int32_t level) {
    return level >= kMinLogLevel && level <= kMaxLogLevel;
}

inline bool IsValidAppenderMode(int32_t mode) {
    return mode == 0 || mode == 1;
}

inline bool IsValidCompressMode(int32_t mode) {
    return mode == 0 || mode == 1;
}

inline bool IsValidCompressLevel(int32_t level) {
    return level >= 1 && level <= 9;
}

inline bool ContainsNul(const std::string& value) {
    return value.find('\0') != std::string::npos;
}

inline bool IsValidLogDir(const std::string& value) {
    if (value.empty() || value.size() > kMaxLogDirBytes || ContainsNul(value)) {
        return false;
    }
    for (char ch : value) {
        if (ch != ' ' && ch != '\t' && ch != '\n' && ch != '\r' && ch != '\f' && ch != '\v') {
            return true;
        }
    }
    return false;
}

inline bool IsValidCacheDir(const std::string& value) {
    return value.size() <= kMaxLogDirBytes && !ContainsNul(value);
}

inline bool IsValidNamePrefix(const std::string& value) {
    if (value.empty() || value.size() > kMaxNamePrefixBytes || ContainsNul(value)) {
        return false;
    }
    for (unsigned char ch : value) {
        if (ch == '/' || ch == '\\' || ch < 32 || ch == 127) {
            return false;
        }
    }
    return true;
}

}  // namespace napi_validation

#endif  // XLOG_NAPI_VALIDATION_H
