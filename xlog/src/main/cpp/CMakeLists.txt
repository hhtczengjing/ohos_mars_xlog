# The minimum version of CMake.
cmake_minimum_required(VERSION 3.5.0)

set(MARS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/mars")
if(NOT EXISTS "${MARS_ROOT}/xlog/src/appender.cc")
    message(FATAL_ERROR "Mars sources are missing. Run python3 scripts/mars_sync.py sync first.")
endif()

project(marsxlog C CXX)

set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

add_compile_options(-ffunction-sections -fdata-sections)
add_compile_options($<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions>)

set(MARS_INCLUDE_DIRS
        "${CMAKE_CURRENT_SOURCE_DIR}"
        "${MARS_ROOT}"
        "${MARS_ROOT}/comm"
        "${MARS_ROOT}/comm/xlogger"
        "${MARS_ROOT}/xlog"
        "${MARS_ROOT}/xlog/src"
        "${MARS_ROOT}/xlog/export_include"
        "${MARS_ROOT}/xlog/crypt"
        "${MARS_ROOT}/xlog/crypt/micro-ecc-master")

# xlog uses only these comm translation units. Do not restore the old glob
# which pulled in networking, DNS, message queues and unrelated platforms.
set(MARS_COMM_SOURCES
        "${MARS_ROOT}/comm/autobuffer.cc"
        "${MARS_ROOT}/comm/boost_exception.cc"
        "${MARS_ROOT}/comm/ptrbuffer.cc"
        "${MARS_ROOT}/comm/strutil.cc"
        "${MARS_ROOT}/comm/mmap_util.cc"
        "${MARS_ROOT}/comm/tickcount.cc"
        "${MARS_ROOT}/comm/time_utils.c"
        "${MARS_ROOT}/comm/assert/__assert.c"
        "${MARS_ROOT}/comm/xlogger/loginfo_extract.c"
        "${MARS_ROOT}/comm/xlogger/xlogger.cc"
        "${MARS_ROOT}/comm/xlogger/xlogger_category.cc"
        "${MARS_ROOT}/comm/xlogger/xloggerbase.c"
        "${MARS_ROOT}/comm/unix/xlogger_threadinfo.cc")

add_library(mars_comm_min STATIC ${MARS_COMM_SOURCES})
target_include_directories(mars_comm_min PUBLIC ${MARS_INCLUDE_DIRS})
target_compile_definitions(mars_comm_min
        PUBLIC OHOS
        PRIVATE MARS_XLOG_MINIMAL "XLOGGER_TAG=\"mars::comm\"")

set(MARS_BOOST_SOURCES
        "${MARS_ROOT}/boost/libs/atomic/src/lockpool.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/codecvt_error_category.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/operations.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/path.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/path_traits.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/portability.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/unique_path.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/utf8_codecvt_facet.cpp"
        "${MARS_ROOT}/boost/libs/filesystem/src/windows_file_codecvt.cpp"
        "${MARS_ROOT}/boost/libs/iostreams/src/file_descriptor.cpp"
        "${MARS_ROOT}/boost/libs/iostreams/src/mapped_file.cpp"
        "${MARS_ROOT}/boost/libs/system/src/error_code.cpp")

add_library(mars_boost_min STATIC ${MARS_BOOST_SOURCES})
target_include_directories(mars_boost_min PUBLIC "${MARS_ROOT}")
target_compile_definitions(mars_boost_min PRIVATE OHOS BOOST_NO_EXCEPTIONS)
target_compile_options(mars_boost_min PRIVATE -w)

set(MARS_XLOG_SOURCES
        "${MARS_ROOT}/xlog/src/appender.cc"
        "${MARS_ROOT}/xlog/src/formater.cc"
        "${MARS_ROOT}/xlog/src/log_base_buffer.cc"
        "${MARS_ROOT}/xlog/src/log_zlib_buffer.cc"
        "${MARS_ROOT}/xlog/src/log_zstd_buffer.cc"
        "${MARS_ROOT}/xlog/src/xlogger_interface.cc"
        "${MARS_ROOT}/xlog/crypt/log_crypt.cc"
        "${MARS_ROOT}/xlog/crypt/micro-ecc-master/uECC.c"
        "${MARS_ROOT}/xlog/ohos/ConsoleLog.cc")

add_library(mars_xlog_core STATIC ${MARS_XLOG_SOURCES})
target_include_directories(mars_xlog_core PUBLIC ${MARS_INCLUDE_DIRS})
target_compile_definitions(mars_xlog_core PRIVATE OHOS "XLOGGER_TAG=\"mars::xlog\"")
target_link_libraries(mars_xlog_core PUBLIC mars_comm_min mars_boost_min)

set(ZSTD_BUILD_STATIC ON CACHE BOOL "Build static zstd library" FORCE)
set(ZSTD_BUILD_SHARED OFF CACHE BOOL "Build shared zstd library" FORCE)
set(ZSTD_SOURCE_DIR "${MARS_ROOT}/zstd")
set(LIBRARY_DIR "${ZSTD_SOURCE_DIR}/lib")
include(GNUInstallDirs)
add_subdirectory("${MARS_ROOT}/zstd/build/cmake/lib" zstd)

add_library(marsxlog SHARED "napi/JS2C_Xlog.cc")
target_include_directories(marsxlog PRIVATE ${MARS_INCLUDE_DIRS})
target_compile_definitions(marsxlog PRIVATE OHOS "XLOGGER_TAG=\"mars::marsxlog\"")
target_link_libraries(marsxlog PRIVATE
        "-Wl,--gc-sections"
        "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/napi/export.exp"
        "-Wl,--start-group"
        mars_xlog_core
        mars_comm_min
        mars_boost_min
        libzstd_static
        "-Wl,--end-group"
        libace_napi.z.so
        libhilog_ndk.z.so
        libz.so)
