#include "mars/comm/ptrbuffer.h"
#include "mars/comm/xlogger/xloggerbase.h"

#include <cstdarg>
#include <cstddef>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>

extern "C" {

void __ASSERT(const char*, int, const char*, const char*) {
    std::abort();
}

void __ASSERT2(const char*, int, const char*, const char*, const char*, ...) {
    std::abort();
}

void __ASSERTV2(const char*, int, const char*, const char*, const char*, va_list) {
    std::abort();
}

}  // extern "C"

namespace mars {
namespace xlog {

void log_formater(const XLoggerInfo* info, const char* body, PtrBuffer& buffer);
size_t log_formater_buffer_size(const char* body);

}  // namespace xlog
}  // namespace mars

int main() {
    const std::string sentinel = "LONG_TAG_BODY_END_REVIEW_4a4";
    const std::string tag(5000, 'T');
    int failures = 0;

    const size_t body_sizes[] = {20 * 1024, 65535};
    for (size_t body_size : body_sizes) {
        std::string body(body_size - sentinel.size(), 'B');
        body += sentinel;

        XLoggerInfo info = {};
        info.level = kLevelInfo;
        info.tag = tag.c_str();
        info.filename = "long_tag_test.cc";
        info.func_name = "verifyLongTag";
        info.line = 1;
        info.timeval.tv_sec = 1766560000;
        info.timeval.tv_usec = 1234;
        info.pid = 1;
        info.tid = 1;
        info.maintid = 1;

        size_t capacity = mars::xlog::log_formater_buffer_size(body.c_str());
        std::unique_ptr<char[]> storage(new char[capacity]());
        PtrBuffer buffer(storage.get(), 0, capacity);
        mars::xlog::log_formater(&info, body.c_str(), buffer);

        std::string rendered(storage.get(), buffer.Length());
        if (rendered.find(sentinel) == std::string::npos) {
            std::cerr << "FAIL: tail sentinel missing for body size " << body_size
                      << ", capacity " << capacity << ", rendered " << buffer.Length() << std::endl;
            ++failures;
        }
        if (rendered.empty() || rendered.back() != '\n') {
            std::cerr << "FAIL: final newline missing for body size " << body_size << std::endl;
            ++failures;
        }
    }

    if (failures != 0) {
        return 1;
    }
    std::cout << "formater long-tag buffer checks passed" << std::endl;
    return 0;
}
