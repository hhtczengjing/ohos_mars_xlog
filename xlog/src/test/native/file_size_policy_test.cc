#include "file_size_policy.h"

#include <iostream>

int main() {
    int failures = 0;
    auto check = [&failures](bool condition, const char* name) {
        if (!condition) {
            std::cerr << "FAIL: " << name << std::endl;
            ++failures;
        }
    };

    check(!mars::xlog::FileSizeLimitReached(0, 0), "zero limit disables rotation");
    check(!mars::xlog::FileSizeLimitReached(100, 0), "non-zero size with zero limit");
    check(!mars::xlog::FileSizeLimitReached(65535, 65536), "size below limit");
    check(mars::xlog::FileSizeLimitReached(65536, 65536), "size exactly at limit");
    check(mars::xlog::FileSizeLimitReached(65537, 65536), "size above limit");

    if (failures != 0) {
        return 1;
    }
    std::cout << "file size policy checks passed" << std::endl;
    return 0;
}
