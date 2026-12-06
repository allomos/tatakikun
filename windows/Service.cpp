#include "Service.h"
#include "Candidates.h"
#include <wrl/client.h>
#include <atomic>
#include <new>
#include <utility>
#include <initguid.h>
#include <inputscope.h>

using Microsoft::WRL::ComPtr;

namespace {
class EditSession final : public ITfEditSession {
public:
    explicit EditSession(std::function<HRESULT(TfEditCookie)> edit) : edit_(std::move(edit)) { AddDllObject(); }
    ~EditSession() { ReleaseDllObject(); }
    STDMETHODIMP QueryInterface(REFIID iid, void** object) override {
        *object = nullptr;
        if (iid != IID_IUnknown && iid != IID_ITfEditSession) return E_NOINTERFACE;
        *object = static_cast<ITfEditSession*>(this);
        AddRef();
        return S_OK;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
    STDMETHODIMP_(ULONG) Release() override {
        const auto refs = --refs_;
        if (!refs) delete this;
        return refs;
    }
    STDMETHODIMP DoEditSession(TfEditCookie cookie) override {
        try { return edit_(cookie); } catch (...) { return E_FAIL; }
    }

private:
    std::atomic<ULONG> refs_{1};
    std::function<HRESULT(TfEditCookie)> edit_;
};

std::optional<Key> Translate(WPARAM vk, LPARAM flags) {
    if (GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0 ||
        GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0) return {};
    switch (vk) {
    case VK_BACK: return Key{Action::Backspace};
    case VK_ESCAPE: return Key{Action::Escape};
    case VK_SPACE: return Key{Action::Space};
    case VK_RETURN: return Key{Action::Enter};
    case VK_LEFT: return Key{Action::Left};
    case VK_RIGHT: return Key{Action::Right};
    case VK_UP: return Key{Action::Up};
    case VK_DOWN: return Key{Action::Down};
    case VK_TAB: if (GetKeyState(VK_SHIFT) >= 0) return Key{Action::Tab}; return {};
    default: break;
    }
    BYTE keyboard[256]{};
    if (!GetKeyboardState(keyboard)) return {};
    WCHAR text[4]{};
    // Do not overwrite the application's dead-key state while testing this key.
    const int count = ToUnicodeEx(static_cast<UINT>(vk), (flags >> 16) & 0xFF,
                                  keyboard, text, ARRAYSIZE(text), 4, GetKeyboardLayout(0));
    if (count != 1) return {};
    const auto c = static_cast<unsigned>(text[0]);
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) return Key{Action::Letter, c};
    if (c >= '0' && c <= '9') return Key{Action::Digit, c};
    if (c > ' ' && c <= '~') return Key{Action::Mark, c};
    return {};
}

bool CompartmentSet(ITfContext* context, REFGUID id) {
    ComPtr<ITfCompartmentMgr> manager;
    ComPtr<ITfCompartment> compartment;
    if (FAILED(context->QueryInterface(IID_PPV_ARGS(&manager))) ||
        FAILED(manager->GetCompartment(id, &compartment))) return false;
    VARIANT value{};
    compartment->GetValue(&value);
    const bool set = value.vt == VT_I4 && value.lVal != 0;
    VariantClear(&value);
    return set;
}

bool Sensitive(ITfContext* context, TfEditCookie cookie, ITfRange* range) {
    ComPtr<ITfReadOnlyProperty> property;
    if (FAILED(context->GetAppProperty(GUID_PROP_INPUTSCOPE, &property))) return false;
    VARIANT value{};
    property->GetValue(cookie, range, &value);
    bool sensitive = false;
    ComPtr<ITfInputScope> scope;
    if (value.vt == VT_UNKNOWN && value.punkVal &&
        SUCCEEDED(value.punkVal->QueryInterface(IID_PPV_ARGS(&scope)))) {
        InputScope* scopes = nullptr;
        UINT count = 0;
        if (SUCCEEDED(scope->GetInputScopes(&scopes, &count))) {
            for (UINT i = 0; i < count; ++i) {
                // The numeric PIN/password scopes have the same privacy expectations.
                if (scopes[i] == IS_PASSWORD || scopes[i] == IS_NUMERIC_PASSWORD ||
                    scopes[i] == IS_NUMERIC_PIN || scopes[i] == IS_ALPHANUMERIC_PIN ||
                    scopes[i] == IS_ALPHANUMERIC_PIN_SET) sensitive = true;
            }
        }
        CoTaskMemFree(scopes);
    }
    VariantClear(&value);
    return sensitive;
}

std::optional<std::wstring> Preceding(ITfRange* range, TfEditCookie cookie) {
    ComPtr<ITfRange> prefix;
    LONG shifted = 0;
    WCHAR text[4]{};
    ULONG count = 0;
    if (FAILED(range->Clone(&prefix)) || FAILED(prefix->Collapse(cookie, TF_ANCHOR_START)) ||
        FAILED(prefix->ShiftStart(cookie, -4, &shifted, nullptr)) ||
        FAILED(prefix->GetText(cookie, 0, text, ARRAYSIZE(text), &count))) return {};
    return std::wstring(text, count);
}

class Service final : public ITfTextInputProcessor, public ITfKeyEventSink,
                      public ITfThreadMgrEventSink, public ITfCompositionSink {
public:
    Service() : panel_([this](int row, int column) {
        if (context_) Request(context_.Get(), Key{Action::Choose, 0, row, column}, TF_ES_ASYNCDONTCARE);
    }) { AddDllObject(); }
    ~Service() { ReleaseDllObject(); }
    STDMETHODIMP QueryInterface(REFIID iid, void** object) override {
        *object = nullptr;
        if (iid == IID_IUnknown || iid == IID_ITfTextInputProcessor)
            *object = static_cast<ITfTextInputProcessor*>(this);
        else if (iid == IID_ITfKeyEventSink)
            *object = static_cast<ITfKeyEventSink*>(this);
        else if (iid == IID_ITfThreadMgrEventSink)
            *object = static_cast<ITfThreadMgrEventSink*>(this);
        else if (iid == IID_ITfCompositionSink)
            *object = static_cast<ITfCompositionSink*>(this);
        else return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
    STDMETHODIMP_(ULONG) Release() override {
        const auto refs = --refs_;
        if (!refs) delete this;
        return refs;
    }

    STDMETHODIMP Activate(ITfThreadMgr* manager, TfClientId id) override {
        if (!manager) return E_INVALIDARG;
        client_ = id;
        manager_ = manager;
        ComPtr<ITfSource> source;
        HRESULT hr = manager_.As(&source);
        if (SUCCEEDED(hr)) {
            hr = source->AdviseSink(IID_ITfThreadMgrEventSink,
                                    static_cast<ITfThreadMgrEventSink*>(this), &threadSink_);
        }
        if (SUCCEEDED(hr)) hr = manager_.As(&keys_);
        if (SUCCEEDED(hr)) hr = keys_->AdviseKeyEventSink(client_, this, TRUE);
        if (FAILED(hr)) Deactivate();
        return hr;
    }

    STDMETHODIMP Deactivate() override {
        panel_.Hide();
        if (context_ && composing_) Request(context_.Get(), Key{Action::Finish}, TF_ES_ASYNCDONTCARE);
        if (keys_) keys_->UnadviseKeyEventSink(client_);
        ComPtr<ITfSource> source;
        if (threadSink_ != TF_INVALID_COOKIE && SUCCEEDED(manager_.As(&source)))
            source->UnadviseSink(threadSink_);
        threadSink_ = TF_INVALID_COOKIE;
        keys_.Reset();
        manager_.Reset();
        return S_OK;
    }

    STDMETHODIMP OnSetFocus(BOOL foreground) override {
        if (!foreground) LoseFocus();
        return S_OK;
    }
    STDMETHODIMP OnSetFocus(ITfDocumentMgr*, ITfDocumentMgr*) override {
        LoseFocus();
        return S_OK;
    }
    STDMETHODIMP OnInitDocumentMgr(ITfDocumentMgr*) override { return S_OK; }
    STDMETHODIMP OnUninitDocumentMgr(ITfDocumentMgr*) override { return S_OK; }
    STDMETHODIMP OnPushContext(ITfContext*) override { LoseFocus(); return S_OK; }
    STDMETHODIMP OnPopContext(ITfContext* context) override {
        if (context == context_.Get()) LoseFocus();
        return S_OK;
    }

    STDMETHODIMP OnTestKeyDown(ITfContext* context, WPARAM w, LPARAM l, BOOL* eaten) override {
        *eaten = ShouldHandle(context, Translate(w, l));
        return S_OK;
    }
    STDMETHODIMP OnKeyDown(ITfContext* context, WPARAM w, LPARAM l, BOOL* eaten) override {
        const auto key = Translate(w, l);
        *eaten = FALSE;
        if (!ShouldHandle(context, key)) return S_OK;
        const auto hr = Request(context, key.value_or(Key{Action::Finish}), TF_ES_SYNC);
        *eaten = key.has_value() && hr == S_OK;
        return S_OK;
    }
    STDMETHODIMP OnTestKeyUp(ITfContext*, WPARAM, LPARAM, BOOL* eaten) override {
        *eaten = FALSE;
        return S_OK;
    }
    STDMETHODIMP OnKeyUp(ITfContext*, WPARAM, LPARAM, BOOL* eaten) override {
        *eaten = FALSE;
        return S_OK;
    }
    STDMETHODIMP OnPreservedKey(ITfContext*, REFGUID, BOOL* eaten) override {
        *eaten = FALSE;
        return S_OK;
    }
    STDMETHODIMP OnCompositionTerminated(TfEditCookie, ITfComposition* composition) override {
        if (composition_.Get() == composition) {
            composition_.Reset();
            panel_.Hide();
            composing_ = false;
            ++revision_;
            if (engineReady_) engine_.Apply(Key{Action::Reset}, {});
        }
        return S_OK;
    }

private:
    bool ShouldHandle(ITfContext* context, const std::optional<Key>& key) const {
        if (!context || CompartmentSet(context, GUID_COMPARTMENT_KEYBOARD_DISABLED) ||
            CompartmentSet(context, GUID_COMPARTMENT_EMPTYCONTEXT)) return false;
        if (composing_ && context_.Get() == context) return true;
        if (!key) return false;
        return key->action == Action::Letter || key->action == Action::Digit ||
               key->action == Action::Mark || key->action == Action::Space;
    }

    void LoseFocus() {
        panel_.Hide();
        if (composing_ && context_) Request(context_.Get(), Key{Action::Finish}, TF_ES_ASYNCDONTCARE);
        else {
            if (engineReady_) engine_.Apply(Key{Action::Reset}, {});
            context_.Reset();
        }
    }

    HRESULT Request(ITfContext* context, Key key, DWORD flags) {
        try {
            ComPtr<ITfContext> document(context);
            ComPtr<Service> self(this);
            ComPtr<ITfEditSession> session;
            const auto revision = revision_;
            session.Attach(new EditSession([self, document, key, revision](TfEditCookie cookie) {
                if (self->revision_ != revision) return S_FALSE;
                return self->Apply(document.Get(), key, cookie);
            }));
            HRESULT result = E_FAIL;
            const auto hr = context->RequestEditSession(client_, session.Get(), flags | TF_ES_READWRITE, &result);
            return FAILED(hr) ? hr : result;
        } catch (...) { return E_FAIL; }
    }

    HRESULT Apply(ITfContext* context, Key key, TfEditCookie cookie) {
        if (context_.Get() != context) {
            if (composition_) return S_FALSE; // Finish in the previous edit context first.
            if (engineReady_) engine_.Apply(Key{Action::Reset}, {});
            context_ = context;
        }
        ComPtr<ITfRange> range;
        if (composition_) {
            if (FAILED(composition_->GetRange(&range))) return S_FALSE;
        } else {
            TF_SELECTION selection{};
            ULONG count = 0;
            if (FAILED(context->GetSelection(cookie, TF_DEFAULT_SELECTION, 1, &selection, &count)) || !count)
                return S_FALSE;
            range.Attach(selection.range);
            if (Sensitive(context, cookie, range.Get())) return S_FALSE;
        }
        if (!engineReady_ && !(engineReady_ = engine_.Open())) return S_FALSE;
        const auto previousAnchor = Anchor(context, cookie, range.Get());
        ++revision_;
        auto result = engine_.Apply(key, Preceding(range.Get(), cookie));
        if (!result.handled) return S_FALSE;

        // A mark or partial match can commit one string and still leave more text to compose.
        if (result.commit || result.rows.empty()) {
            if (result.deleteBefore > 0) {
                LONG shifted = 0;
                range->ShiftStart(cookie, -result.deleteBefore, &shifted, nullptr);
            }
            if (result.commit || composition_) {
                const auto text = result.commit.value_or(L"");
                const auto hr = range->SetText(cookie, 0, text.c_str(), static_cast<LONG>(text.size()));
                if (FAILED(hr)) return FailedEdit(cookie, hr);
                EndComposition(cookie);
                range->Collapse(cookie, TF_ANCHOR_END);
                SetSelection(context, cookie, range.Get());
            }
        }
        if (!result.rows.empty()) {
            if (!composition_) {
                ComPtr<ITfContextComposition> contextComposition;
                HRESULT hr = context->QueryInterface(IID_PPV_ARGS(&contextComposition));
                if (SUCCEEDED(hr)) hr = contextComposition->StartComposition(cookie, range.Get(), this, &composition_);
                if (FAILED(hr) || !composition_) return FailedEdit(cookie, FAILED(hr) ? hr : E_FAIL);
            }
            const auto hr = range->SetText(cookie, 0, result.input.c_str(), static_cast<LONG>(result.input.size()));
            if (FAILED(hr)) return FailedEdit(cookie, hr);
            ComPtr<ITfRange> end;
            if (SUCCEEDED(range->Clone(&end))) {
                end->Collapse(cookie, TF_ANCHOR_END);
                SetSelection(context, cookie, end.Get());
            }
            composing_ = true;
            auto anchor = Anchor(context, cookie, range.Get());
            if (!anchor) anchor = previousAnchor;
            if (anchor) panel_.Show(result, anchor->window, anchor->rect);
            else panel_.Hide();
        } else {
            composing_ = false;
            panel_.Hide();
        }
        return S_OK;
    }

    void EndComposition(TfEditCookie cookie) {
        // EndComposition may synchronously call OnCompositionTerminated.
        auto current = std::move(composition_);
        if (current) current->EndComposition(cookie);
    }

    HRESULT FailedEdit(TfEditCookie cookie, HRESULT error) {
        EndComposition(cookie);
        engine_.Apply(Key{Action::Reset}, {});
        composing_ = false;
        panel_.Hide();
        return error;
    }

    static void SetSelection(ITfContext* context, TfEditCookie cookie, ITfRange* range) {
        TF_SELECTION selection{range, {TF_AE_NONE, FALSE}};
        context->SetSelection(cookie, 1, &selection);
    }

    struct PanelAnchor { HWND window; RECT rect; };

    static std::optional<PanelAnchor> Anchor(ITfContext* context, TfEditCookie cookie, ITfRange* range) {
        ComPtr<ITfContextView> view;
        PanelAnchor anchor{};
        BOOL clipped = FALSE;
        if (FAILED(context->GetActiveView(&view)) ||
            FAILED(view->GetTextExt(cookie, range, &anchor.rect, &clipped)) ||
            (anchor.rect.left == 0 && anchor.rect.right == 0 &&
             anchor.rect.top == 0 && anchor.rect.bottom == 0)) return {};
        view->GetWnd(&anchor.window);
        if (!anchor.window) anchor.window = GetFocus();
        return anchor;
    }

    std::atomic<ULONG> refs_{1};
    TfClientId client_ = TF_CLIENTID_NULL;
    DWORD threadSink_ = TF_INVALID_COOKIE;
    unsigned revision_ = 0;
    ComPtr<ITfThreadMgr> manager_;
    ComPtr<ITfKeystrokeMgr> keys_;
    ComPtr<ITfContext> context_;
    ComPtr<ITfComposition> composition_;
    bool composing_ = false;
    bool engineReady_ = false;
    Engine engine_;
    Candidates panel_;
};
} // namespace

HRESULT CreateService(REFIID iid, void** result) {
    try {
        ComPtr<Service> service;
        service.Attach(new Service);
        return service->QueryInterface(iid, result);
    } catch (...) { return E_OUTOFMEMORY; }
}
