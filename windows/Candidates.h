#pragma once

#include "Engine.h"
#include <functional>

class Candidates {
public:
    explicit Candidates(std::function<void(int, int)> select) : select_(std::move(select)) {}
    ~Candidates();
    void Show(const Edit& edit, HWND owner, RECT caret);
    void Hide();

private:
    static LRESULT CALLBACK Procedure(HWND window, UINT message, WPARAM w, LPARAM l);
    void Paint();
    HWND window_ = nullptr;
    HFONT font_ = nullptr;
    int lineHeight_ = 0;
    int columnWidth_ = 0;
    int padding_ = 0;
    int firstRow_ = 0;
    int visibleRows_ = 0;
    int row_ = 0;
    int column_ = 0;
    std::vector<std::vector<std::wstring>> rows_;
    std::function<void(int, int)> select_;
};
