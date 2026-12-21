// ============================================================================
//  laya-lf-service - the LingoFuse IPC front end of laya.cpp.
//
//  The Python service (U:\laya\py\layaservice) and this executable answer the
//  same nine APIs on the same endpoint, with the same envelope:
//
//      request   {"v":1,"seq":N,"data":{...}}
//      success   {"ok":true,"v":1,"api":"laya.predict","data":{...},
//                 "meta":{"elapsed_ms":1.2,"uid":"","ts":1765...,"api":"..."}}
//      failure   {"ok":false,"v":1,"api":"...","error":{"code":"...","message":"..."},"meta":{...}}
//
//  Inference is laya::agent from this tree: it reads the same
//  model.safetensors checkpoint the Python side reads, so the two services can
//  be swapped under the Pascal demos without a client change.
//
//  The service owns no model until the first inference call: health and
//  catalog answer in milliseconds on a cold machine, exactly like the Python
//  service (which defers the torch import).
// ============================================================================

#include "laya/runtime.hpp"
#include "LingoFuse.h"
#include "ggml.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

namespace {

using laya::json;
namespace fs = std::filesystem;

constexpr const char* kServiceName = "laya_service";
constexpr const char* kDefaultEndpoint = "ipc:laya_service";
constexpr int kProtocolVersion = 1;

// A desktop service stays alive until it is told otherwise. The idle policy
// below is now opt-in through --idle-exit: a caller is assumed gone after 90 s
// of silence and the process leaves 5 s after the caller list empties, but the
// default never takes that path. Demos attach and detach between runs, and a
// service that disappears after a quiet minute makes every gap pay a cold start.
constexpr int64_t kCallerTtlMs = 90000;
constexpr int64_t kIdleGraceMs = 5000;
constexpr int64_t kTickMs = 50;

std::atomic<bool> g_running{true};
std::atomic<int64_t> g_last_activity_ms{0};
std::atomic<int64_t> g_predict_count{0};

std::mutex g_model_mu;  // guards g_agents and every inference call
std::map<std::string, std::unique_ptr<laya::agent>> g_agents;

fs::path g_models_root;
std::string g_default_variant = "multilingual";

// Device selection. "automatic" takes CUDA as soon as the build contains the
// backend and the machine exposes a device; the explicit forms never degrade
// quietly, because a service that answers from the CPU while it claims CUDA
// looks healthy and is the hardest failure to notice.
enum class device_mode { automatic, cpu, cuda };
device_mode g_requested_device = device_mode::automatic;
std::string g_backend_label = "cpu";  // resolved backend, not the request
bool g_want_cuda = false;             // resolved decision handed to the engine
int g_cuda_devices = 0;               // devices the driver really exposes
std::string g_cuda_device;            // description of device 0
std::string g_loaded_backend;         // backend the preloaded checkpoint opened
std::string g_loaded_device;          // device the preloaded checkpoint opened
bool g_idle_exit = false;  // opt-in: --idle-exit only
int64_t g_start_ms = 0;
std::string g_last_error;
std::string g_endpoint = kDefaultEndpoint;

const char* device_mode_name(device_mode mode) {
    switch (mode) {
        case device_mode::cuda: return "cuda";
        case device_mode::cpu: return "cpu";
        default: return "auto";
    }
}

int64_t now_ms() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::steady_clock::now().time_since_epoch())
        .count();
}

void touch() { g_last_activity_ms.store(now_ms()); }

// ---------------------------------------------------------------- payload io
// The wire convention is the one lingofuse.lf_io and the Pascal client share:
// UTF-8 bytes followed by a single NUL. LF_ReadStringBytes / LF_WriteStringBytes
// implement exactly that, including the cursor bookkeeping, so the service uses
// them instead of raw buffer calls.
std::string read_call(void* hnd) {
    const int64_t size = LF_GetSize(static_cast<TDataHnd>(hnd));
    if (size <= 0) return std::string();
    std::string text(static_cast<size_t>(size) + 1, '\0');
    const int64_t got =
        LF_ReadStringBytes(static_cast<TDataHnd>(hnd), text.data(), static_cast<int64_t>(text.size()));
    if (got <= 0) return std::string();
    text.resize(static_cast<size_t>(got));
    while (!text.empty() && (text.back() == '\0' || text.back() == '\n' || text.back() == '\r'))
        text.pop_back();
    return text;
}

void write_call(void* hnd, const std::string& text) {
    LF_SetPos(static_cast<TDataHnd>(hnd), 0);
    // LF_WriteStringBytes appends the terminating NUL itself.
    LF_WriteStringBytes(static_cast<TDataHnd>(hnd), text.data(), static_cast<int64_t>(text.size()));
}

// ---------------------------------------------------------------- envelopes
json meta_for(const std::string& api, double elapsed_ms) {
    json m;
    m["elapsed_ms"] = elapsed_ms;
    m["uid"] = "";
    m["ts"] = static_cast<int64_t>(std::chrono::system_clock::to_time_t(std::chrono::system_clock::now()));
    m["api"] = api;
    return m;
}

std::string ok_envelope(const std::string& api, const json& data, double elapsed_ms) {
    json out;
    out["ok"] = true;
    out["v"] = kProtocolVersion;
    out["api"] = api;
    out["data"] = data.is_null() ? json::object() : data;
    out["meta"] = meta_for(api, elapsed_ms);
    return out.dump();
}

std::string error_envelope(const std::string& api, const std::string& code, const std::string& message,
                           double elapsed_ms) {
    json out;
    out["ok"] = false;
    out["v"] = kProtocolVersion;
    out["api"] = api;
    out["error"] = {{"code", code}, {"message", message}};
    out["meta"] = meta_for(api, elapsed_ms);
    return out.dump();
}

// ---------------------------------------------------------------- request
struct request {
    json params = json::object();
    bool bad = false;
    std::string bad_message;
};

request parse_request(const std::string& text) {
    request r;
    if (text.empty()) return r;
    json body;
    try {
        body = json::parse(text);
    } catch (const std::exception& e) {
        r.bad = true;
        r.bad_message = std::string("request body is not JSON: ") + e.what();
        return r;
    }
    if (!body.is_object()) {
        r.bad = true;
        r.bad_message = "request body must be a JSON object";
        return r;
    }
    if (body.contains("data") && body["data"].is_object()) {
        r.params = body["data"];
    } else {
        for (auto it = body.begin(); it != body.end(); ++it) {
            if (it.key() != "v" && it.key() != "seq") r.params[it.key()] = it.value();
        }
    }
    return r;
}

// ---------------------------------------------------------------- variants
// "laya" is the English checkpoint in the Python service; laya.cpp calls the
// same directory models/laya.  Two layouts are accepted under --models:
//
//   flat (shared with Python, root download_models.py):
//     models/laya  models/laya-multilingual  models/laya-typed-decisions
//   legacy nested:
//     models/laya  models/laya/multilingual  models/laya/typed-decisions
//
// The flat layout is preferred when both exist, so one model store serves both
// Python and C++ without downloading the weights twice.
fs::path variant_dir(const std::string& variant) {
    fs::path root = g_models_root;
    std::error_code ec;
    if (variant.empty() || variant == "english" || variant == "laya") return root / "laya";
    std::string flat_name = variant == "multilingual" ? "laya-multilingual" :
                            variant == "typed-decisions" ? "laya-typed-decisions" :
                            std::string();
    if (!flat_name.empty()) {
        fs::path flat = root / flat_name;
        if (fs::exists(flat / "model.safetensors", ec)) return flat;
        fs::path nested = root / "laya" / variant;
        if (fs::exists(nested / "model.safetensors", ec)) return nested;
        if (fs::is_directory(flat, ec)) return flat;
        return nested;
    }
    return root / "laya" / variant;
}

std::vector<std::string> available_variants() {
    std::vector<std::string> out;
    std::error_code ec;
    for (const char* name : {"english", "multilingual", "typed-decisions"}) {
        if (fs::exists(variant_dir(name) / "model.safetensors", ec)) out.push_back(name);
    }
    return out;
}

// Builds one agent on the resolved backend. The engine throws when the backend
// cannot be opened, so a wrong GPU claim fails loudly instead of answering from
// the CPU while the service pretends otherwise.
laya::agent& acquire_agent(const std::string& variant) {
    auto it = g_agents.find(variant);
    if (it != g_agents.end()) return *it->second;
    const fs::path dir = variant_dir(variant);
    if (!fs::exists(dir / "model.safetensors")) {
        throw std::runtime_error("no checkpoint under " + dir.string());
    }
    auto built = std::make_unique<laya::agent>(
        dir, g_want_cuda ? laya::backend_type::cuda : laya::backend_type::cpu, laya::precision_type::fp32,
        /*flash=*/false, /*tensor_core=*/false, /*allow_truncation=*/false);
    auto& slot = g_agents[variant];
    slot = std::move(built);
    std::cerr << "[laya.service] loaded " << variant << " from " << dir.string()
              << " backend=" << slot->backend_name() << " device=" << slot->device_name() << std::endl;
    return *slot;
}

// ---------------------------------------------------------------- handlers
json handle_health() {
    json data;
    data["service"] = kServiceName;
    data["endpoint"] = g_endpoint;
    data["models_root"] = g_models_root.string();
    const auto variants = available_variants();
    data["checkpoints"] = variants;
    data["checkpoint_dirs"] = json::object();
    for (const auto& v : variants) data["checkpoint_dirs"][v] = variant_dir(v).string();
    json loaded = json::array();
    // Report the backend and device each checkpoint actually opened. A field
    // that echoes the request cannot be used to debug an idle GPU.
    json loaded_devices = json::object();
    {
        std::lock_guard<std::mutex> lock(g_model_mu);
        for (const auto& [name, agent] : g_agents) {
            loaded.push_back(name);
            loaded_devices[name] = {{"backend", agent->backend_name()}, {"device", agent->device_name()}};
        }
    }
    data["loaded"] = loaded;
    data["loaded_devices"] = loaded_devices;
    data["default_model"] = g_default_variant;
    data["auto_fetch"] = false;  // native service reads files; run download_models.py first
    data["device_requested"] = device_mode_name(g_requested_device);
    data["backend"] = g_backend_label;
    data["cuda_available"] = g_cuda_devices > 0;
    data["cuda_devices"] = g_cuda_devices;
    data["cuda_device"] = g_cuda_device;
    data["uptime_s"] = static_cast<double>(now_ms() - g_start_ms) / 1000.0;
    data["predict_count"] = g_predict_count.load();
    data["router_ready"] = !g_agents.empty();
    data["last_error"] = g_last_error;
    // The Python service reports its interpreter here; a native build reports
    // the engine it is, so a UI that prints the row still has something true.
    data["python"] = "n/a (native C++)";
    data["platform"] = "native";
    data["laya_version"] = "laya.cpp";
    data["torch_version"] = "n/a (ggml)";
    data["total_calls"] = g_predict_count.load();
    data["clients"] = json::array();
    data["policy"] = {{"caller_ttl_s", kCallerTtlMs / 1000},
                      {"grace_s", kIdleGraceMs / 1000},
                      {"idle_exit", g_idle_exit}};
    return data;
}

json handle_catalog() {
    json data;
    data["laya_version"] = "laya.cpp";
    data["checkpoints"] = available_variants();
    data["question_types"] = json::array({"choice", "score", "noul"});
    data["limits"] = {{"state_chars", 200000}, {"questions", 32}, {"batch_states", 64}, {"options_per_choice", 32}};
    data["protocol"] = kProtocolVersion;
    // The Python service builds presets from laya.presets; the native build
    // reads the same document if the operator exported it once, and reports an
    // empty table otherwise (the demos that need presets live on the Python
    // service or ship their own question set).
    json presets = json::object();
    const fs::path presets_path = g_models_root / "presets.json";
    std::error_code ec;
    if (fs::exists(presets_path, ec)) {
        try {
            std::ifstream f(presets_path);
            presets = json::parse(f);
        } catch (const std::exception& e) {
            presets["__error__"] = e.what();
        }
    }
    data["presets"] = presets;
    return data;
}

const std::string& pick_variant(const json& params) {
    static thread_local std::string chosen;
    if (params.contains("model") && params["model"].is_string() && !params["model"].get<std::string>().empty())
        chosen = params["model"].get<std::string>();
    else
        chosen = g_default_variant;
    return chosen;
}

json handle_predict(const json& params, std::string& code) {
    if (!params.contains("state")) {
        code = "BAD_REQUEST";
        throw std::runtime_error("missing 'state'");
    }
    if (!params.contains("questions") || !params["questions"].is_object()) {
        code = "BAD_REQUEST";
        throw std::runtime_error("missing 'questions'");
    }
    const std::string variant = pick_variant(params);
    json item = json::object();
    item["state"] = params["state"];
    item["questions"] = params["questions"];
    json requests = json::array({item});

    std::lock_guard<std::mutex> lock(g_model_mu);
    auto& agent = acquire_agent(variant);
    json results = agent.predict(requests, false);
    if (!results.is_array() || results.empty()) throw std::runtime_error("predict returned no result");
    g_predict_count.fetch_add(1);
    return results[0];
}

json handle_batch(const json& params, std::string& code) {
    if (!params.contains("states") || !params["states"].is_array() || params["states"].empty()) {
        code = "BAD_REQUEST";
        throw std::runtime_error("'states' must be a non-empty array");
    }
    if (!params.contains("questions") || !params["questions"].is_object()) {
        code = "BAD_REQUEST";
        throw std::runtime_error("missing 'questions'");
    }
    const std::string variant = pick_variant(params);
    json requests = json::array();
    for (const auto& state : params["states"]) {
        json item = json::object();
        item["state"] = state;
        item["questions"] = params["questions"];
        requests.push_back(item);
    }
    std::lock_guard<std::mutex> lock(g_model_mu);
    auto& agent = acquire_agent(variant);
    json results = agent.predict(requests, false);
    g_predict_count.fetch_add(static_cast<int64_t>(requests.size()));
    return results;
}

json handle_route(const json& params) {
    json data;
    data["model"] = pick_variant(params);
    data["repo"] = "";
    data["reason"] = "native build: the variant is pinned, not detected";
    data["detection"] = {{"language", ""}, {"script", ""}};
    return data;
}

}  // namespace

// ---------------------------------------------------------------- callbacks
namespace {

void LF_CDECL on_health(void*, void*, void* output) {
    const int64_t t0 = now_ms();
    touch();
    write_call(output, ok_envelope("laya.health", handle_health(), static_cast<double>(now_ms() - t0)));
}

void LF_CDECL on_catalog(void*, void*, void* output) {
    const int64_t t0 = now_ms();
    touch();
    write_call(output, ok_envelope("laya.catalog", handle_catalog(), static_cast<double>(now_ms() - t0)));
}

void LF_CDECL on_predict(void*, void* input, void* output) {
    const int64_t t0 = now_ms();
    touch();
    const std::string api = "laya.predict";
    const request r = parse_request(read_call(input));
    if (r.bad) {
        write_call(output, error_envelope(api, "BAD_REQUEST", r.bad_message, static_cast<double>(now_ms() - t0)));
        return;
    }
    std::string code = "INFERENCE_FAILED";
    try {
        json answer = handle_predict(r.params, code);
        write_call(output, ok_envelope(api, answer, static_cast<double>(now_ms() - t0)));
        const int64_t spent = now_ms() - t0;
        if (spent > 500)
            std::cerr << "[laya.service] predict answered in " << spent << " ms" << std::endl;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        std::cerr << "[laya.service] predict failed: " << e.what() << std::endl;
        write_call(output, error_envelope(api, code, e.what(), static_cast<double>(now_ms() - t0)));
    }
}

void LF_CDECL on_batch(void*, void* input, void* output) {
    const int64_t t0 = now_ms();
    touch();
    const std::string api = "laya.batch";
    const request r = parse_request(read_call(input));
    if (r.bad) {
        write_call(output, error_envelope(api, "BAD_REQUEST", r.bad_message, static_cast<double>(now_ms() - t0)));
        return;
    }
    std::string code = "INFERENCE_FAILED";
    try {
        write_call(output, ok_envelope(api, handle_batch(r.params, code), static_cast<double>(now_ms() - t0)));
    } catch (const std::exception& e) {
        g_last_error = e.what();
        std::cerr << "[laya.service] batch failed: " << e.what() << std::endl;
        write_call(output, error_envelope(api, code, e.what(), static_cast<double>(now_ms() - t0)));
    }
}

void LF_CDECL on_route(void*, void* input, void* output) {
    const int64_t t0 = now_ms();
    touch();
    const std::string api = "laya.route";
    const request r = parse_request(read_call(input));
    if (r.bad) {
        write_call(output, error_envelope(api, "BAD_REQUEST", r.bad_message, static_cast<double>(now_ms() - t0)));
        return;
    }
    try {
        write_call(output, ok_envelope(api, handle_route(r.params), static_cast<double>(now_ms() - t0)));
    } catch (const std::exception& e) {
        write_call(output, error_envelope(api, "INTERNAL", e.what(), static_cast<double>(now_ms() - t0)));
    }
}

void LF_CDECL on_echo(void*, void* input, void* output) {
    const int64_t t0 = now_ms();
    touch();
    // Echo answers with the request object it was given, so a client can prove
    // the whole payload survived the bridge (the Python service does the same).
    const std::string text = read_call(input);
    const request r = parse_request(text);
    json data = r.bad ? json{{"raw", text}} : r.params;
    write_call(output, ok_envelope("laya.echo", data, static_cast<double>(now_ms() - t0)));
}

void LF_CDECL on_ping(void*, void*, void* output) {
    const int64_t t0 = now_ms();
    touch();
    write_call(output, ok_envelope("laya.ping", json{{"pong", true}, {"service", kServiceName}},
                                   static_cast<double>(now_ms() - t0)));
}

void LF_CDECL on_bye(void*, void* input, void* output) {
    const int64_t t0 = now_ms();
    const request r = parse_request(read_call(input));
    std::string reason = "caller left";
    if (!r.bad && r.params.contains("reason") && r.params["reason"].is_string())
        reason = r.params["reason"].get<std::string>();
    std::cerr << "[laya.service] bye (" << reason << ")" << std::endl;
    // Do not stop: the Python service answers bye and keeps its idle grace so a
    // second demo can attach. Same here.
    write_call(output, ok_envelope("laya.bye", json{{"bye", true}}, static_cast<double>(now_ms() - t0)));
}

void LF_CDECL on_shutdown(void*, void*, void* output) {
    const int64_t t0 = now_ms();
    write_call(output, ok_envelope("laya.shutdown", json{{"stopping", true}},
                                   static_cast<double>(now_ms() - t0)));
    g_running.store(false);
}

}  // namespace

// ---------------------------------------------------------------- main
namespace {

struct options {
    fs::path models;
    std::string variant = "multilingual";
    std::string endpoint = kDefaultEndpoint;
    device_mode device = device_mode::automatic;
    bool idle_exit = false;
};

std::string exe_directory() {
#ifdef _WIN32
    char buf[MAX_PATH * 4];
    const DWORD n = GetModuleFileNameA(nullptr, buf, static_cast<DWORD>(sizeof(buf)));
    if (n > 0 && n < sizeof(buf)) {
        std::string p(buf, static_cast<size_t>(n));
        const size_t s = p.find_last_of("\\/");
        if (s != std::string::npos) return p.substr(0, s);
    }
#endif
    return ".";
}

bool looks_like_models_root(const fs::path& dir) {
    std::error_code ec;
    if (!fs::is_directory(dir, ec)) return false;
    for (const char* rel : {"laya/model.safetensors",
                            "laya-multilingual/model.safetensors",
                            "laya-typed-decisions/model.safetensors",
                            "laya/multilingual/model.safetensors",
                            "laya/typed-decisions/model.safetensors"}) {
        if (fs::exists(dir / rel, ec)) return true;
    }
    return false;
}

fs::path discover_models_root(const fs::path& here) {
    std::error_code ec;
    fs::path cur = fs::absolute(here, ec);
    if (ec) cur = here;
    for (int depth = 0; depth < 8 && !cur.empty(); ++depth) {
        fs::path candidate = cur / "models";
        if (looks_like_models_root(candidate)) return candidate;
        fs::path parent = cur.parent_path();
        if (parent == cur) break;
        cur = parent;
    }
    fs::path local = here / "models";
    if (!fs::exists(local, ec) && fs::exists(here / ".." / "models", ec))
        return fs::absolute(here / ".." / "models", ec);
    return fs::absolute(local, ec);
}

void usage() {
    std::cout << "laya-lf-service [options]\n"
                 "  --models DIR         checkpoint root (default: nearest models/ above the exe; flat or nested layout)\n"
                 "  --variant NAME       english | multilingual | typed-decisions (default multilingual)\n"
                 "  --endpoint ADDR      LingoFuse address (default ipc:laya_service)\n"
                 "  --cuda               force CUDA; exit 7 when no device is visible\n"
                 "  --cpu                force CPU\n"
                 "  --auto               pick CUDA when a device is present (default)\n"
                 "  --no-idle-exit       keep running after the last caller leaves (default; kept for scripts)\n"
                 "  --idle-exit          opt in: leave 95 s after the last caller disappears\n"
                 "  --help\n"
                 "Same nine APIs and the same JSON envelope as the Python service:\n"
                 "  laya.health catalog predict route batch echo ping bye shutdown\n";
}

bool parse(options& o, int argc, char** argv) {
    const std::string here = exe_directory();
    o.models = discover_models_root(fs::path(here));
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if (a == "--help" || a == "-h") {
            usage();
            return false;
        } else if (a == "--models" && i + 1 < argc) {
            o.models = argv[++i];
        } else if (a == "--variant" && i + 1 < argc) {
            o.variant = argv[++i];
        } else if (a == "--endpoint" && i + 1 < argc) {
            o.endpoint = argv[++i];
        } else if (a == "--cuda") {
            o.device = device_mode::cuda;
        } else if (a == "--cpu") {
            o.device = device_mode::cpu;
        } else if (a == "--auto") {
            o.device = device_mode::automatic;
        } else if (a == "--no-idle-exit") {
            o.idle_exit = false;
        } else if (a == "--idle-exit") {
            o.idle_exit = true;
        } else {
            std::cerr << "[service] unknown option: " << a << "\n";
            usage();
            return false;
        }
    }
    return true;
}

}  // namespace

namespace {

// ggml emits some events at DEBUG level from inside the compute loop, and this
// service used to print all of them. The loudest is "disabling CUDA graphs due to
// GPU architecture", which fires twice per request on every card below compute
// capability 7.0 (Pascal: P40, GTX 10x0): expected, harmless, and repeated until
// it buries real warnings. Keep INFO/WARN/ERROR untouched and say each distinct
// DEBUG sentence once, so the information survives without the wall of text.
void laya_log(ggml_log_level level, const char * text, void *) {
    if (level != GGML_LOG_LEVEL_DEBUG) { std::fputs(text, stderr); return; }
    static std::mutex guard;
    static std::set<std::string> already_said;
    std::lock_guard<std::mutex> lock(guard);
    if (!already_said.insert(text).second) return;
    std::fputs(text, stderr);
}

}  // namespace

int main(int argc, char** argv) {
    ggml_log_set(laya_log, nullptr);
    options o;
    if (!parse(o, argc, argv)) return 0;

    g_models_root = fs::absolute(o.models);
    g_default_variant = o.variant;
    g_requested_device = o.device;

    // Probe the driver before a checkpoint is touched: the first lines of the
    // log must say whether this machine can put the model on a GPU.
#ifdef LAYA_CUDA
    std::cout << "[laya.service] build: cuda + cpu backends\n";
#else
    std::cout << "[laya.service] build: cpu only (no CUDA backend compiled in)\n";
#endif
    g_cuda_devices = laya::cuda_device_count();
    if (g_cuda_devices > 0) g_cuda_device = laya::cuda_device_description(0);
    std::cout << "[laya.service] cuda devices: " << g_cuda_devices;
    if (g_cuda_devices > 0) std::cout << " (device 0: " << g_cuda_device << ")";
    std::cout << std::endl;
    // Every visible device is named: a run that claims to be on the GPU must
    // also show which card was picked, otherwise "it feels like the CPU" cannot
    // be answered from the log. A BI/CC string here is the fastest way to see
    // that an old driver only exposes the first device.
    for (int i = 0; i < g_cuda_devices; ++i)
        std::cout << "[laya.service] cuda device " << i << ": " << laya::cuda_device_description(i) << std::endl;
    if (g_cuda_devices == 0)
        std::cout << "[laya.service] no CUDA device visible: only the CPU backend can be used on this machine"
                  << std::endl;

    // An explicit --cuda has no silent failure mode: without a device the
    // service stops here, because answering from the CPU is not what was asked.
    if (o.device == device_mode::cuda && g_cuda_devices == 0) {
        std::cerr << "[laya.service] --cuda was requested but no CUDA device is visible; "
                     "install the NVIDIA driver or start the service with --cpu\n";
        return 7;
    }
    g_want_cuda = o.device == device_mode::cuda ||
                  (o.device == device_mode::automatic && g_cuda_devices > 0);
    g_backend_label = g_want_cuda ? "cuda" : "cpu";
    std::cout << "[laya.service] device mode: " << device_mode_name(o.device)
              << ", resolved backend: " << g_backend_label << std::endl;
    g_endpoint = o.endpoint;
    g_idle_exit = o.idle_exit;
    std::cout << "[laya.service] idle exit: " << (o.idle_exit ? "on (--idle-exit)" : "off, staying resident")
              << std::endl;
    g_start_ms = now_ms();
    g_last_activity_ms.store(g_start_ms);

    // The DLL loader must run before any other LF_* call, otherwise every
    // entry point dereferences a null function pointer.
    if (!LF_LoadLibrary()) {
        std::cerr << "[service] LF_LoadLibrary failed: LingoFuse64.dll not found "
                     "(looked in the exe directory and PATH)\n";
        return 2;
    }

    LF_SetOption("Quiet", "True");
    LF_ResetPrepare();
    if (LF_PrepareService(g_endpoint.c_str(), g_endpoint.c_str()) < 0) {
        std::cerr << "[service] LF_PrepareService rejected " << g_endpoint << "\n";
        LF_FreeLibrary();
        return 3;
    }

    TAppHnd app = LF_CreateApp(kServiceName, "laya decision engine (native C++)");
    if (!app) {
        std::cerr << "[service] LF_CreateApp failed\n";
        LF_FreeLibrary();
        return 4;
    }

    // A service only listens; the app namespace becomes reachable once a client
    // tunnel on the advertised address attaches this app (the peer model in
    // LingoFuse.h). Without this, callers get an empty handle for every API.
    const int cli_rc = LF_PrepareClient(g_endpoint.c_str(), app);
    if (cli_rc < 0) {
        std::cerr << "[service] LF_PrepareClient rejected " << g_endpoint << ": rc=" << cli_rc << "\n";
        LF_FreeLibrary();
        return 3;
    }

    struct api { const char* name; const char* desc; LF_CallFunc fn; };
    const api apis[] = {
        {"laya.health", "service and checkpoint status", on_health},
        {"laya.catalog", "question vocabulary and limits", on_catalog},
        {"laya.predict", "one state against a question set", on_predict},
        {"laya.route", "checkpoint decision", on_route},
        {"laya.batch", "many states in one call", on_batch},
        {"laya.echo", "payload round trip", on_echo},
        {"laya.ping", "liveness", on_ping},
        {"laya.bye", "caller is leaving", on_bye},
        {"laya.shutdown", "stop the service", on_shutdown},
    };
    for (const auto& a : apis) {
        if (!LF_RegisterCall(app, a.name, a.desc, nullptr, a.fn)) {
            std::cerr << "[service] register " << a.name << " failed\n";
            LF_FreeLibrary();
            return 5;
        }
        std::cout << "[laya.service] exposed " << a.name << "\n";
    }

    const int done = LF_PrepareDone();
    if (done != 1) {
        std::cerr << "[service] LF_PrepareDone failed: rc=" << done << "\n";
        LF_ExitMainThread();
        LF_Shutdown();
        LF_FreeLibrary();
        return 6;
    }

    std::signal(SIGINT, [](int) { g_running.store(false); });
    std::signal(SIGTERM, [](int) { g_running.store(false); });

    // Load the default checkpoint up front. A cold load takes several seconds
    // and a caller would otherwise pay it inside its first laya.predict, where
    // a stalled response looks like a dead service.
    {
        const int64_t t_load = now_ms();
        std::lock_guard<std::mutex> lock(g_model_mu);
        try {
            laya::agent& first = acquire_agent(g_default_variant);
            g_loaded_backend = first.backend_name();
            g_loaded_device = first.device_name();
            std::cout << "[laya.service] preloaded " << g_default_variant << " in " << (now_ms() - t_load)
                      << " ms on backend=" << g_loaded_backend << " device=" << g_loaded_device << std::endl;
            // The request was already resolved against the device count, so a
            // different backend here means the GPU could not take the weights.
            if (g_want_cuda && g_loaded_backend.rfind("CUDA", 0) != 0)
                std::cerr << "[laya.service] WARNING: CUDA was requested but the engine opened backend="
                          << g_loaded_backend << std::endl;
        } catch (const std::exception& e) {
            g_last_error = e.what();
            // Automatic mode may still serve from the CPU, but the reason is
            // printed and kept in last_error; nothing degrades quietly.
            if (g_want_cuda && o.device == device_mode::automatic) {
                std::cerr << "[laya.service] WARNING: CUDA preload failed (" << e.what()
                          << "); falling back to the CPU backend" << std::endl;
                // The same sentence on stdout: demo launchers keep stdout and
                // drop stderr, and a CPU fallback that only lives in stderr is
                // invisible in exactly the run that has to explain itself.
                std::cout << "[laya.service] WARNING: this machine has " << g_cuda_devices
                          << " CUDA device(s) but the engine could not take the checkpoint on the GPU ("
                          << e.what() << "); running on CPU. A 'no kernel image' style failure means the"
                             " executable was built for a different compute capability."
                          << std::endl;
                g_want_cuda = false;
                g_backend_label = "cpu";
                try {
                    laya::agent& first = acquire_agent(g_default_variant);
                    g_loaded_backend = first.backend_name();
                    g_loaded_device = first.device_name();
                    std::cout << "[laya.service] preloaded " << g_default_variant << " on the CPU fallback in "
                              << (now_ms() - t_load) << " ms (device=" << g_loaded_device << ")" << std::endl;
                } catch (const std::exception& fallback) {
                    g_last_error = fallback.what();
                    std::cerr << "[laya.service] CPU fallback failed: " << fallback.what() << std::endl;
                }
            } else {
                std::cerr << "[laya.service] preload failed for " << g_default_variant << ": " << e.what()
                          << " (predict will retry lazily)" << std::endl;
            }
        }
    }

    std::cout << "[laya.service] listening on " << g_endpoint << " (app=" << kServiceName
              << ", models=" << g_models_root.string() << ", backend=" << g_backend_label << ")" << std::endl;

    // Drain LingoFuse's own status queue so a long run does not grow it.
    int64_t idle_since = 0;
    while (g_running.load()) {
        while (LF_GetStatusCount() > 0) {
            const char* s = LF_GetStatus();
            if (!s) break;
            std::cout << "[LF] " << s << "\n";
        }
        if (g_idle_exit) {
            const int64_t idle = now_ms() - g_last_activity_ms.load();
            if (idle > kCallerTtlMs) {
                if (idle_since == 0) {
                    idle_since = now_ms();
                    std::cout << "[laya.service] no caller for " << (kCallerTtlMs / 1000) << "s, exiting in "
                              << (kIdleGraceMs / 1000) << "s\n";
                } else if (now_ms() - idle_since > kIdleGraceMs) {
                    std::cout << "[laya.service] idle shutdown now\n";
                    break;
                }
            } else {
                idle_since = 0;
            }
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(kTickMs));
    }

    g_running.store(false);
    {
        std::lock_guard<std::mutex> lock(g_model_mu);
        g_agents.clear();  // unique_ptr releases every runtime here
    }
    LF_ExitMainThread();
    LF_Shutdown();
    LF_FreeApp(app);
    LF_FreeLibrary();
    std::cout << "[OK] Server stopped (network loop stopped, App freed)\n";
    return 0;
}
