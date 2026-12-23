#include "napi/native_api.h"
#include "hilog/log.h"
#include "xlogger.h"
#include "xlogger_interface.h"
#include "log_crypt.h"
#include "NapiValidation.h"

#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <string>

#define LOG_DOMAIN 0x0201
#define LOG_TAG "XLOG"
#define LONGTHREADID2INT(a) ((a >> 32) ^ ((a & 0xFFFF)))

constexpr double NAPI_MAX_SAFE_INTEGER = 9007199254740991.0;

static bool JsValueToString(napi_env env, napi_value value, std::string& target) {
    napi_valuetype value_type = napi_undefined;
    if (napi_typeof(env, value, &value_type) != napi_ok || value_type != napi_string) {
        return false;
    }

    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return false;
    }

    std::unique_ptr<char[]> buffer(new (std::nothrow) char[length + 1]);
    if (buffer.get() == nullptr) {
        return false;
    }

    size_t copied = 0;
    if (napi_get_value_string_utf8(env, value, buffer.get(), length + 1, &copied) != napi_ok) {
        return false;
    }

    target.assign(buffer.get(), copied);
    return true;
}

static bool JsGetInt64(napi_env env, napi_value value, int64_t& target) {
    napi_valuetype value_type = napi_undefined;
    if (napi_typeof(env, value, &value_type) != napi_ok || value_type != napi_number) {
        return false;
    }

    double number = 0;
    if (napi_get_value_double(env, value, &number) != napi_ok || !std::isfinite(number)
        || std::floor(number) != number || number < -NAPI_MAX_SAFE_INTEGER || number > NAPI_MAX_SAFE_INTEGER) {
        return false;
    }

    target = static_cast<int64_t>(number);
    return true;
}

static bool JsGetInt32(napi_env env, napi_value value, int32_t& target) {
    int64_t number = 0;
    if (!JsGetInt64(env, value, number) || number < std::numeric_limits<int32_t>::min()
        || number > std::numeric_limits<int32_t>::max()) {
        return false;
    }

    target = static_cast<int32_t>(number);
    return true;
}

static bool JsGetBool(napi_env env, napi_value value, bool& target) {
    napi_valuetype value_type = napi_undefined;
    if (napi_typeof(env, value, &value_type) != napi_ok || value_type != napi_boolean) {
        return false;
    }
    return napi_get_value_bool(env, value, &target) == napi_ok;
}

static bool JsGetNamedProperty(napi_env env, napi_value object, const char* name, napi_value& value) {
    napi_valuetype object_type = napi_undefined;
    return napi_typeof(env, object, &object_type) == napi_ok && object_type == napi_object
           && napi_get_named_property(env, object, name, &value) == napi_ok;
}

static bool JsReadInt32Property(napi_env env, napi_value object, const char* name, int32_t& target) {
    napi_value value = nullptr;
    return JsGetNamedProperty(env, object, name, value) && JsGetInt32(env, value, target);
}

static bool JsReadStringProperty(napi_env env, napi_value object, const char* name, std::string& target) {
    napi_value value = nullptr;
    return JsGetNamedProperty(env, object, name, value) && JsValueToString(env, value, target);
}

struct JsXLogConfig {
    int32_t level = 0;
    mars::xlog::XLogConfig config;
};

static bool JsReadLogConfig(napi_env env, napi_value object, JsXLogConfig& result, std::string& error) {
    int32_t level = 0;
    int32_t mode = 0;
    int32_t compress_mode = 0;
    int32_t compress_level = 0;
    int32_t cache_days = 0;
    std::string log_dir;
    std::string name_prefix;
    std::string pub_key;
    std::string cache_dir;

    if (!JsReadInt32Property(env, object, "level", level) || !napi_validation::IsValidLogLevel(level)) {
        error = "config.level must be an integer between 0 and 6";
        return false;
    }
    if (!JsReadInt32Property(env, object, "mode", mode) || !napi_validation::IsValidAppenderMode(mode)) {
        error = "config.mode must be 0 (Async) or 1 (Sync)";
        return false;
    }
    if (!JsReadStringProperty(env, object, "logDir", log_dir) || !napi_validation::IsValidLogDir(log_dir)) {
        error = "config.logDir must be a non-empty path without NUL and at most 360 UTF-8 bytes";
        return false;
    }
    if (!JsReadStringProperty(env, object, "namePrefix", name_prefix)
        || !napi_validation::IsValidNamePrefix(name_prefix)) {
        error = "config.namePrefix must be a safe file name of at most 128 UTF-8 bytes";
        return false;
    }
    if (!JsReadStringProperty(env, object, "pubKey", pub_key)) {
        error = "config.pubKey must be a string";
        return false;
    }
    if (!mars::xlog::XlogValidatePubKey(pub_key.c_str())) {
        error = "config.pubKey is not a valid secp256k1 public key";
        return false;
    }
    if (!JsReadInt32Property(env, object, "compressMode", compress_mode)
        || !napi_validation::IsValidCompressMode(compress_mode)) {
        error = "config.compressMode must be 0 (zlib) or 1 (zstd)";
        return false;
    }
    if (!JsReadInt32Property(env, object, "compressLevel", compress_level)
        || !napi_validation::IsValidCompressLevel(compress_level)) {
        error = "config.compressLevel must be an integer between 1 and 9";
        return false;
    }
    if (!JsReadStringProperty(env, object, "cacheDir", cache_dir)
        || !napi_validation::IsValidCacheDir(cache_dir)) {
        error = "config.cacheDir must be a string without NUL and at most 360 UTF-8 bytes";
        return false;
    }
    if (!JsReadInt32Property(env, object, "cacheDays", cache_days) || cache_days < 0) {
        error = "config.cacheDays must be a non-negative integer";
        return false;
    }

    result.level = level;
    result.config.mode_ = static_cast<mars::xlog::TAppenderMode>(mode);
    result.config.logdir_ = log_dir;
    result.config.nameprefix_ = name_prefix;
    result.config.pub_key_ = pub_key;
    result.config.compress_mode_ = static_cast<mars::xlog::TCompressMode>(compress_mode);
    result.config.compress_level_ = compress_level;
    result.config.cachedir_ = cache_dir;
    result.config.cache_days_ = cache_days;
    return true;
}

static napi_value JsTypeError(napi_env env, const std::string& message) {
    napi_throw_type_error(env, nullptr, message.c_str());
    return nullptr;
}

struct JsOwnerState {
    napi_env env = nullptr;
    uint64_t token = 0;
    JsOwnerState* next = nullptr;
};

static JsOwnerState* g_owner_states = nullptr;
static std::mutex g_owner_states_mutex;

static uint64_t JsCurrentOwnerToken(napi_env env) {
    std::lock_guard<std::mutex> lock(g_owner_states_mutex);
    for (JsOwnerState* state = g_owner_states; state != nullptr; state = state->next) {
        if (state->env == env) {
            return state->token;
        }
    }
    return 0;
}

static void JsClearOwnerToken(napi_env env, uint64_t token) {
    std::lock_guard<std::mutex> lock(g_owner_states_mutex);
    for (JsOwnerState* state = g_owner_states; state != nullptr; state = state->next) {
        if (state->env == env && state->token == token) {
            state->token = 0;
            return;
        }
    }
}

static void JsOwnerEnvCleanup(void* data) {
    JsOwnerState* state = static_cast<JsOwnerState*>(data);
    uint64_t token = 0;
    {
        std::lock_guard<std::mutex> lock(g_owner_states_mutex);
        JsOwnerState** link = &g_owner_states;
        while (*link != nullptr && *link != state) {
            link = &(*link)->next;
        }
        if (*link == state) {
            *link = state->next;
        }
        token = state->token;
    }

    if (token != 0) {
        mars::xlog::appender_close_owner(token);
    }
    delete state;
}

static bool JsRegisterOwner(napi_env env, uint64_t token) {
    {
        std::lock_guard<std::mutex> lock(g_owner_states_mutex);
        for (JsOwnerState* state = g_owner_states; state != nullptr; state = state->next) {
            if (state->env == env) {
                state->token = token;
                return true;
            }
        }
    }

    std::unique_ptr<JsOwnerState> state(new (std::nothrow) JsOwnerState());
    if (state.get() == nullptr) {
        return false;
    }
    state->env = env;
    state->token = token;

    {
        std::lock_guard<std::mutex> lock(g_owner_states_mutex);
        state->next = g_owner_states;
        g_owner_states = state.get();
    }

    napi_status status = napi_add_env_cleanup_hook(env, JsOwnerEnvCleanup, state.get());
    if (status != napi_ok) {
        std::lock_guard<std::mutex> lock(g_owner_states_mutex);
        JsOwnerState** link = &g_owner_states;
        while (*link != nullptr && *link != state.get()) {
            link = &(*link)->next;
        }
        if (*link == state.get()) {
            *link = state->next;
        }
        return false;
    }

    state.release();
    return true;
}

// export const logWrite2: (logInstancePtr: number, level: number, tag: string, filename: string, funcName: string, line: number, pid: number, tid: number, mainTid: number, log: string) => void;
static napi_value logWrite2(napi_env env, napi_callback_info info) {
    size_t argc = 10;
    napi_value args[10] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 10) {
        return JsTypeError(env, "logWrite2 requires 10 arguments");
    }

    int64_t log_instance_ptr = 0;
    int32_t level = 0;
    int32_t line = 0;
    int64_t pid = 0;
    int64_t tid = 0;
    int32_t main_tid = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetInt32(env, args[1], level) || !napi_validation::IsValidWriteLevel(level)
        || !JsGetInt32(env, args[5], line)
        || !JsGetInt64(env, args[6], pid) || !JsGetInt64(env, args[7], tid)
        || !JsGetInt32(env, args[8], main_tid)) {
        return JsTypeError(env, "logWrite2 received invalid numeric arguments or level");
    }

    std::string tag;
    std::string filename;
    std::string funcname;
    std::string log;
    if (!JsValueToString(env, args[2], tag) || !JsValueToString(env, args[3], filename)
        || !JsValueToString(env, args[4], funcname) || !JsValueToString(env, args[9], log)) {
        return JsTypeError(env, "logWrite2 tag, filename, funcName and log must be strings");
    }

    XLoggerInfo xlog_info = XLOGGER_INFO_INITIALIZER;
    gettimeofday(&xlog_info.timeval, NULL);
    xlog_info.level = (TLogLevel)level;
    xlog_info.line = line;
    xlog_info.pid = (int)pid;
    xlog_info.tid = LONGTHREADID2INT(tid);
    xlog_info.maintid = LONGTHREADID2INT(main_tid);
    xlog_info.tag = tag.c_str();
    xlog_info.filename = filename.c_str();
    xlog_info.func_name = funcname.c_str();

    mars::xlog::XloggerWrite(static_cast<uintptr_t>(log_instance_ptr), &xlog_info, log.c_str());
    return nullptr;
}

// export const getLogLevel: (logInstancePtr: number) => number;
static napi_value getLogLevel(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return JsTypeError(env, "getLogLevel requires logInstancePtr");
    }
    int64_t log_instance_ptr = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0) {
        return JsTypeError(env, "logInstancePtr must be a non-negative integer");
    }

    napi_value result;
    napi_create_int32(env, mars::xlog::GetLevel(static_cast<uintptr_t>(log_instance_ptr)), &result);
    return result;
}

// export const setLogLevel: (logInstancePtr: number, level: number) => void;
static napi_value setLogLevel(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "setLogLevel requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    int32_t level = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetInt32(env, args[1], level) || !napi_validation::IsValidLogLevel(level)) {
        return JsTypeError(env, "setLogLevel level must be an integer between 0 and 6");
    }

    bool allowed = true;
    if (log_instance_ptr == 0) {
        allowed = mars::xlog::appender_set_level_owner(JsCurrentOwnerToken(env), level);
    } else {
        mars::xlog::SetLevel(static_cast<uintptr_t>(log_instance_ptr), static_cast<TLogLevel>(level));
    }
    if (!allowed) {
        return JsTypeError(env, "only the default appender owner can change the global log level");
    }
    return nullptr;
}

// export const setAppenderMode: (logInstancePtr: number, mode: number) => void;
static napi_value setAppenderMode(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "setAppenderMode requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    int32_t mode = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetInt32(env, args[1], mode) || !napi_validation::IsValidAppenderMode(mode)) {
        return JsTypeError(env, "setAppenderMode mode must be 0 (Async) or 1 (Sync)");
    }

    bool allowed = true;
    if (log_instance_ptr == 0) {
        allowed = mars::xlog::appender_setmode_owner(
            JsCurrentOwnerToken(env), static_cast<mars::xlog::TAppenderMode>(mode));
    } else {
        mars::xlog::SetAppenderMode(static_cast<uintptr_t>(log_instance_ptr),
                                    static_cast<mars::xlog::TAppenderMode>(mode));
    }
    if (!allowed) {
        return JsTypeError(env, "only the default appender owner can change its mode");
    }
    return nullptr;
}

// export const newXlogInstance: (xlogConfig: Object) => number;
static napi_value newXlogInstance(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return JsTypeError(env, "newXlogInstance requires a config object");
    }

    JsXLogConfig parsed;
    std::string error;
    if (!JsReadLogConfig(env, args[0], parsed, error)) {
        return JsTypeError(env, error);
    }

    mars::comm::XloggerCategory *category =
        mars::xlog::NewXloggerInstance(parsed.config, (TLogLevel)parsed.level);
    if (nullptr == category) {
        napi_value result;
        napi_create_int32(env, 0, &result);
        return result;
    }

    napi_value category_pointer;
    napi_create_int64(env, reinterpret_cast<uintptr_t>(category), &category_pointer);
    return category_pointer;
}

// export const getXlogInstance: (namePrefix: string) => number;
static napi_value getXlogInstance(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return JsTypeError(env, "getXlogInstance requires namePrefix");
    }
    std::string name_prefix;
    if (!JsValueToString(env, args[0], name_prefix)) {
        return JsTypeError(env, "namePrefix must be a string");
    }

    mars::comm::XloggerCategory *category = mars::xlog::GetXloggerInstance(name_prefix.c_str());
    if (nullptr == category) {
        napi_value result;
        napi_create_int32(env, 0, &result);
        return result;
    }

    napi_value result;
    napi_create_int64(env, reinterpret_cast<uintptr_t>(category), &result);
    return result;
}

// export const releaseXlogInstance: (namePrefix: string) => void;
static napi_value releaseXlogInstance(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return JsTypeError(env, "releaseXlogInstance requires namePrefix");
    }
    std::string name_prefix;
    if (!JsValueToString(env, args[0], name_prefix)) {
        return JsTypeError(env, "namePrefix must be a string");
    }

    mars::xlog::ReleaseXloggerInstance(name_prefix.c_str());
    return nullptr;
}

// export const setConsoleLogOpen: (logInstancePtr: number, isOpen: boolean) => void;
static napi_value setConsoleLogOpen(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "setConsoleLogOpen requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    bool is_open = false;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetBool(env, args[1], is_open)) {
        return JsTypeError(env, "setConsoleLogOpen received invalid arguments");
    }

    bool allowed = true;
    if (log_instance_ptr == 0) {
        allowed = mars::xlog::appender_set_console_log_owner(JsCurrentOwnerToken(env), is_open);
    } else {
        mars::xlog::SetConsoleLogOpen(static_cast<uintptr_t>(log_instance_ptr), is_open);
    }
    if (!allowed) {
        return JsTypeError(env, "only the default appender owner can change console logging");
    }
    return nullptr;
}

// export const appenderOpen: (xlogConfig: Object) => number;
static napi_value appenderOpen(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 4) {
        return JsTypeError(env, "appenderOpen requires config, maxFileSize, maxAliveTime and consoleLog");
    }

    JsXLogConfig parsed;
    std::string error;
    if (!JsReadLogConfig(env, args[0], parsed, error)) {
        return JsTypeError(env, error);
    }

    int64_t max_file_size = 0;
    int64_t max_alive_time = 0;
    bool console_log = false;
    if (!JsGetInt64(env, args[1], max_file_size) || max_file_size < 0
        || !JsGetInt64(env, args[2], max_alive_time) || max_alive_time < 0
        || !JsGetBool(env, args[3], console_log)) {
        return JsTypeError(env, "appenderOpen received invalid size, alive-time or console arguments");
    }

    uint64_t owner_token = mars::xlog::appender_open_with_options(
        parsed.config, static_cast<uint64_t>(max_file_size), static_cast<long>(max_alive_time), console_log);
    if (0 != owner_token) {
        if (!JsRegisterOwner(env, owner_token)) {
            mars::xlog::appender_close_owner(owner_token);
            return JsTypeError(env, "failed to register appender owner cleanup");
        }
        xlogger_SetLevel((TLogLevel)parsed.level);
    }

    napi_value result;
    napi_create_int64(env, static_cast<int64_t>(owner_token), &result);
    return result;
}

// export const appenderClose: (ownerToken: number) => boolean;
static napi_value appenderClose(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        return JsTypeError(env, "appenderClose requires an ownerToken");
    }
    int64_t owner_token = 0;
    if (!JsGetInt64(env, args[0], owner_token) || owner_token < 0) {
        return JsTypeError(env, "ownerToken must be a non-negative integer");
    }

    uint64_t token = static_cast<uint64_t>(owner_token);
    if (JsCurrentOwnerToken(env) != token) {
        napi_value result;
        napi_get_boolean(env, false, &result);
        return result;
    }
    bool closed = mars::xlog::appender_close_owner(token);
    if (closed) {
        JsClearOwnerToken(env, token);
    }
    napi_value result;
    napi_get_boolean(env, closed, &result);
    return result;
}

// export const appenderFlush: (logInstancePtr: number, isSync: boolean) => void;
static napi_value appenderFlush(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "appenderFlush requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    bool is_sync = false;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetBool(env, args[1], is_sync)) {
        return JsTypeError(env, "appenderFlush received invalid arguments");
    }

    mars::xlog::Flush(static_cast<uintptr_t>(log_instance_ptr), is_sync);
    return nullptr;
}

// export const setMaxFileSize: (logInstancePtr: number, maxSize: number) => void;
static napi_value setMaxFileSize(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "setMaxFileSize requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    int64_t max_size = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetInt64(env, args[1], max_size) || max_size < 0) {
        return JsTypeError(env, "maxSize must be a non-negative safe integer");
    }

    bool allowed = true;
    if (log_instance_ptr == 0) {
        allowed = mars::xlog::appender_set_max_file_size_owner(
            JsCurrentOwnerToken(env), static_cast<uint64_t>(max_size));
    } else {
        mars::xlog::SetMaxFileSize(static_cast<uintptr_t>(log_instance_ptr), static_cast<long>(max_size));
    }
    if (!allowed) {
        return JsTypeError(env, "only the default appender owner can change maxFileSize");
    }
    return nullptr;
}

// export const setMaxAliveTime: (logInstancePtr: number, maxTime: number) => void;
static napi_value setMaxAliveTime(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};

    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        return JsTypeError(env, "setMaxAliveTime requires 2 arguments");
    }
    int64_t log_instance_ptr = 0;
    int64_t max_time = 0;
    if (!JsGetInt64(env, args[0], log_instance_ptr) || log_instance_ptr < 0
        || !JsGetInt64(env, args[1], max_time) || max_time < 0) {
        return JsTypeError(env, "maxTime must be a non-negative safe integer");
    }

    bool allowed = true;
    if (log_instance_ptr == 0) {
        allowed = mars::xlog::appender_set_max_alive_duration_owner(
            JsCurrentOwnerToken(env), static_cast<long>(max_time));
    } else {
        mars::xlog::SetMaxAliveTime(static_cast<uintptr_t>(log_instance_ptr), static_cast<long>(max_time));
    }
    if (!allowed) {
        return JsTypeError(env, "only the default appender owner can change maxAliveTime");
    }
    return nullptr;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        { "logWrite2", nullptr, logWrite2, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "getLogLevel", nullptr, getLogLevel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setLogLevel", nullptr, setLogLevel, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setAppenderMode", nullptr, setAppenderMode, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "newXlogInstance", nullptr, newXlogInstance, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "getXlogInstance", nullptr, getXlogInstance, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "releaseXlogInstance", nullptr, releaseXlogInstance, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setConsoleLogOpen", nullptr, setConsoleLogOpen, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "appenderOpen", nullptr, appenderOpen, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "appenderClose", nullptr, appenderClose, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "appenderFlush", nullptr, appenderFlush, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setMaxFileSize", nullptr, setMaxFileSize, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "setMaxAliveTime", nullptr, setMaxAliveTime, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module demoModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "marsxlog",
    .nm_priv = ((void*)0),
    .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterMarsxlogModule(void)
{
    napi_module_register(&demoModule);
}

void ExportXlog() {
}
