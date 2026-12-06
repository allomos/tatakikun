#include "Engine.h"
#include <shlobj.h>
#include <filesystem>

extern HINSTANCE module;

std::wstring ModulePath() {
    std::wstring path(32768, L'\0');
    const auto size = GetModuleFileNameW(module, path.data(), static_cast<DWORD>(path.size()));
    path.resize(size < path.size() ? size : 0);
    return path;
}

std::wstring FromUtf8(const char* text) {
    const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, nullptr, 0);
    if (!size) return {};
    std::wstring result(size, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, result.data(), size);
    result.pop_back();
    return result;
}

std::string ToUtf8(const std::wstring& text) {
    const int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, nullptr, 0, nullptr, nullptr);
    if (!size) return {};
    std::string result(size, '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, result.data(), size, nullptr, nullptr);
    result.pop_back();
    return result;
}

Engine::~Engine() {
    if (engine_) destroy_(engine_);
    if (dll_) FreeLibrary(dll_);
}

bool Engine::Open() {
    if (dll_) return engine_ != nullptr;
    const auto home = std::filesystem::path(ModulePath()).parent_path();
    if (home.empty()) return false;
    const auto library = home / L"TatakikunEngine.dll";
    dll_ = LoadLibraryExW(library.c_str(), nullptr,
                         LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll_) return false;
    const auto create = reinterpret_cast<Create>(GetProcAddress(dll_, "ttk_create"));
    destroy_ = reinterpret_cast<Destroy>(GetProcAddress(dll_, "ttk_destroy"));
    apply_ = reinterpret_cast<ApplyEdit>(GetProcAddress(dll_, "ttk_windows_edit"));
    if (!create || !destroy_ || !apply_) return false;
    // Swift may keep runtime worker threads after the last keyboard object is destroyed.
    // Keep the code they run mapped until the host process exits.
    HMODULE resident = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN, library.c_str(), &resident)) return false;

    PWSTR local = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local))) {
        data_ = std::wstring(local) + L"\\Tatakikun";
        CoTaskMemFree(local);
        CreateDirectoryW(data_.c_str(), nullptr);
    }
    engine_ = create(ToUtf8(home / L"packs").c_str(), ToUtf8(data_).c_str());
    return engine_ != nullptr;
}

Edit Engine::Apply(Key key, const std::optional<std::wstring>& before) {
    struct HistoryLock {
        HANDLE file = INVALID_HANDLE_VALUE;
        ~HistoryLock() { if (file != INVALID_HANDLE_VALUE) CloseHandle(file); }
    } lock;
    if (!data_.empty()) {
        lock.file = CreateFileW((data_ + L"\\history.lock").c_str(), GENERIC_WRITE, 0, nullptr,
                                OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    }
    const auto history = ToUtf8(data_ + L"\\history.tsv");
    const auto preceding = before ? ToUtf8(*before) : std::string();
    Edit result;
    result.handled = apply_(
        engine_, static_cast<int>(key.action), key.scalar, key.row, key.column,
        before ? preceding.c_str() : nullptr,
        lock.file != INVALID_HANDLE_VALUE ? history.c_str() : nullptr, &result,
        [](void* context, const char* commit, const char* input, int before, int row, int column) {
            auto& edit = *static_cast<Edit*>(context);
            if (commit) edit.commit = FromUtf8(commit);
            edit.input = FromUtf8(input);
            edit.deleteBefore = before;
            edit.row = row;
            edit.column = column;
        },
        [](void* context, int row, int, const char* text) {
            auto& rows = static_cast<Edit*>(context)->rows;
            if (rows.size() <= static_cast<size_t>(row)) rows.resize(row + 1);
            rows[row].push_back(FromUtf8(text));
        }) != 0;
    return result;
}
