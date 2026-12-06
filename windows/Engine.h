#pragma once

#include <windows.h>
#include <optional>
#include <string>
#include <vector>

enum class Action { Letter, Digit, Backspace, Escape, Space, Enter, Left, Right, Up, Down, Tab,
                    Mark, Choose, Finish, Reset };

struct Key {
    Action action;
    unsigned scalar = 0;
    int row = 0;
    int column = 0;
};

struct Edit {
    bool handled = false;
    std::optional<std::wstring> commit;
    std::wstring input;
    int deleteBefore = 0;
    int row = 0;
    int column = 0;
    std::vector<std::vector<std::wstring>> rows;
};

std::wstring ModulePath();
std::wstring FromUtf8(const char* text);
std::string ToUtf8(const std::wstring& text);

class Engine {
public:
    ~Engine();
    bool Open();
    Edit Apply(Key key, const std::optional<std::wstring>& before);

private:
    using ReportEdit = void (*)(void*, const char*, const char*, int, int, int);
    using ReportCandidate = void (*)(void*, int, int, const char*);
    using Create = void* (*)(const char*, const char*);
    using Destroy = void (*)(void*);
    using ApplyEdit = int (*)(void*, int, unsigned, int, int, const char*, const char*, void*,
                              ReportEdit, ReportCandidate);
    HMODULE dll_ = nullptr;
    void* engine_ = nullptr;
    Destroy destroy_ = nullptr;
    ApplyEdit apply_ = nullptr;
    std::wstring data_;
};
