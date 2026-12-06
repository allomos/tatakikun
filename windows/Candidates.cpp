#include "Candidates.h"
#include <windowsx.h>
#include <algorithm>
#include <mutex>

extern HINSTANCE module;
static constexpr auto className = L"Allomos.Tatakikun.Candidates";
static std::mutex windowClass;

Candidates::~Candidates() { Hide(); }

void Candidates::Hide() {
    {
        const std::lock_guard guard(windowClass);
        if (window_) DestroyWindow(window_);
        UnregisterClassW(className, module);
    }
    if (font_) DeleteObject(font_);
    window_ = nullptr;
    font_ = nullptr;
    rows_.clear();
}

void Candidates::Show(const Edit& edit, HWND owner, RECT caret) {
    if (edit.rows.empty()) {
        Hide();
        return;
    }
    if (!window_ || GetWindow(window_, GW_OWNER) != owner) {
        Hide();
        const std::lock_guard guard(windowClass);
        WNDCLASSW wc{};
        wc.hInstance = module;
        wc.lpszClassName = className;
        wc.lpfnWndProc = Procedure;
        wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        RegisterClassW(&wc);
        window_ = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                                 className, L"Tatakikun", WS_POPUP | WS_BORDER,
                                 0, 0, 0, 0, owner, nullptr, module, this);
        if (!window_) return;
    }
    const auto dpi = GetDpiForWindow(owner);
    const int scale = dpi ? dpi : 96;
    lineHeight_ = MulDiv(33, scale, 96);
    padding_ = MulDiv(10, scale, 96);
    if (font_) DeleteObject(font_);
    font_ = CreateFontW(-MulDiv(17, scale, 96), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                        CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");

    rows_ = edit.rows;
    row_ = edit.row;
    column_ = edit.column;
    MONITORINFO monitor{sizeof(monitor)};
    GetMonitorInfoW(MonitorFromRect(&caret, MONITOR_DEFAULTTONEAREST), &monitor);
    // Keep the selected row on screen when the expanded list has hundreds of candidates.
    const int roomBelow = monitor.rcWork.bottom - caret.bottom;
    const int roomAbove = caret.top - monitor.rcWork.top;
    const int capacity = std::max(1, (std::max(roomBelow, roomAbove) - 2) / lineHeight_);
    visibleRows_ = std::min(static_cast<int>(rows_.size()), capacity);
    firstRow_ = std::clamp(row_ - visibleRows_ + 1, 0, static_cast<int>(rows_.size()) - visibleRows_);
    int cols = 1;
    int measured = 0;
    const auto dc = GetDC(window_);
    const auto previous = SelectObject(dc, font_);
    for (int index = firstRow_; index < firstRow_ + visibleRows_; ++index) {
        auto& row = rows_[index];
        cols = std::max(cols, static_cast<int>(row.size()));
        for (size_t i = 0; i < row.size(); ++i) {
            row[i] = std::to_wstring(i + 1) + L"  " + row[i];
            SIZE size{};
            GetTextExtentPoint32W(dc, row[i].c_str(), static_cast<int>(row[i].size()), &size);
            measured = std::max(measured, static_cast<int>(size.cx));
        }
    }
    SelectObject(dc, previous);
    ReleaseDC(window_, dc);
    columnWidth_ = std::max(1, std::min(measured + 2 * padding_,
                                       static_cast<int>(monitor.rcWork.right - monitor.rcWork.left - 2) / cols));
    const int width = columnWidth_ * cols + 2;
    const int height = lineHeight_ * visibleRows_ + 2;
    const int x = std::max(static_cast<int>(monitor.rcWork.left),
                          std::min(static_cast<int>(caret.left), static_cast<int>(monitor.rcWork.right) - width));
    const int y = caret.bottom + height <= monitor.rcWork.bottom
        ? caret.bottom : std::max(static_cast<int>(monitor.rcWork.top), static_cast<int>(caret.top) - height);
    SetWindowPos(window_, HWND_TOPMOST, x, y, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    InvalidateRect(window_, nullptr, FALSE);
}

LRESULT CALLBACK Candidates::Procedure(HWND window, UINT message, WPARAM w, LPARAM l) {
    if (message == WM_NCCREATE) {
        const auto data = reinterpret_cast<CREATESTRUCTW*>(l)->lpCreateParams;
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(data));
    }
    auto* panel = reinterpret_cast<Candidates*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if (panel && message == WM_NCDESTROY) panel->window_ = nullptr;
    if (panel && message == WM_PAINT && panel->window_ == window) {
        panel->Paint();
        return 0;
    }
    if (panel && message == WM_LBUTTONUP && panel->lineHeight_ && panel->columnWidth_) {
        const int row = panel->firstRow_ + GET_Y_LPARAM(l) / panel->lineHeight_;
        const int col = GET_X_LPARAM(l) / panel->columnWidth_;
        if (row >= 0 && row < static_cast<int>(panel->rows_.size()) && col >= 0 &&
            col < static_cast<int>(panel->rows_[row].size())) panel->select_(row, col);
        return 0;
    }
    return DefWindowProcW(window, message, w, l);
}

void Candidates::Paint() {
    PAINTSTRUCT paint{};
    const auto dc = BeginPaint(window_, &paint);
    FillRect(dc, &paint.rcPaint, GetSysColorBrush(COLOR_WINDOW));
    const auto previous = SelectObject(dc, font_);
    SetBkMode(dc, TRANSPARENT);
    for (int position = 0; position < visibleRows_; ++position) {
        const int row = firstRow_ + position;
        for (size_t col = 0; col < rows_[row].size(); ++col) {
            RECT rect{static_cast<LONG>(col * columnWidth_), static_cast<LONG>(position * lineHeight_),
                      static_cast<LONG>((col + 1) * columnWidth_), static_cast<LONG>((position + 1) * lineHeight_)};
            const bool selected = row == row_ && col == static_cast<size_t>(column_);
            if (selected) FillRect(dc, &rect, GetSysColorBrush(COLOR_HIGHLIGHT));
            SetTextColor(dc, GetSysColor(selected ? COLOR_HIGHLIGHTTEXT : COLOR_WINDOWTEXT));
            rect.left += padding_;
            rect.right -= padding_;
            DrawTextW(dc, rows_[row][col].c_str(), -1, &rect,
                      DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | DT_END_ELLIPSIS);
        }
    }
    SelectObject(dc, previous);
    EndPaint(window_, &paint);
}
