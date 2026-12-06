#include "Service.h"
#include "Engine.h"
#include <wrl/client.h>
#include <atomic>
#include <new>

using Microsoft::WRL::ComPtr;

// {B861358E-C4AF-41D8-BC68-8A3CDEE42610}
extern const CLSID serviceId = {0xb861358e, 0xc4af, 0x41d8, {0xbc, 0x68, 0x8a, 0x3c, 0xde, 0xe4, 0x26, 0x10}};
// {A18F92BF-33D2-4C8C-A20E-68652B714AE9}
extern const GUID profileId = {0xa18f92bf, 0x33d2, 0x4c8c, {0xa2, 0x0e, 0x68, 0x65, 0x2b, 0x71, 0x4a, 0xe9}};
HINSTANCE module = nullptr;
static std::atomic<long> objects{0};
void AddDllObject() { ++objects; }
void ReleaseDllObject() { --objects; }

namespace {
class Factory final : public IClassFactory {
public:
    Factory() { AddDllObject(); }
    ~Factory() { ReleaseDllObject(); }
    STDMETHODIMP QueryInterface(REFIID iid, void** object) override {
        *object = nullptr;
        if (iid != IID_IUnknown && iid != IID_IClassFactory) return E_NOINTERFACE;
        *object = static_cast<IClassFactory*>(this);
        AddRef();
        return S_OK;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
    STDMETHODIMP_(ULONG) Release() override {
        const auto refs = --refs_;
        if (!refs) delete this;
        return refs;
    }
    STDMETHODIMP CreateInstance(IUnknown* outer, REFIID iid, void** result) override {
        *result = nullptr;
        return outer ? CLASS_E_NOAGGREGATION : CreateService(iid, result);
    }
    STDMETHODIMP LockServer(BOOL lock) override {
        if (lock) AddDllObject(); else ReleaseDllObject();
        return S_OK;
    }
private:
    std::atomic<ULONG> refs_{1};
};

std::wstring ClassKey() {
    WCHAR guid[39]{};
    StringFromGUID2(serviceId, guid, ARRAYSIZE(guid));
    return std::wstring(L"Software\\Classes\\CLSID\\") + guid;
}

HRESULT RegisterClassPath() {
    const auto classKey = ClassKey();
    const auto serverKey = classKey + L"\\InprocServer32";
    const auto path = ModulePath();
    if (path.empty()) return E_FAIL;
    constexpr WCHAR name[] = L"Tatakikun";
    constexpr WCHAR threading[] = L"Apartment";
    auto status = RegSetKeyValueW(HKEY_LOCAL_MACHINE, classKey.c_str(), nullptr, REG_SZ, name, sizeof(name));
    if (!status) status = RegSetKeyValueW(HKEY_LOCAL_MACHINE, serverKey.c_str(), nullptr, REG_SZ,
                                         path.c_str(), static_cast<DWORD>((path.size() + 1) * sizeof(WCHAR)));
    if (!status) status = RegSetKeyValueW(HKEY_LOCAL_MACHINE, serverKey.c_str(), L"ThreadingModel",
                                         REG_SZ, threading, sizeof(threading));
    return HRESULT_FROM_WIN32(status);
}

HRESULT RegisterProfile(bool install) {
    const auto initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(initialized) && initialized != RPC_E_CHANGED_MODE) return initialized;
    HRESULT result;
    {
        ComPtr<ITfInputProcessorProfileMgr> profiles;
        ComPtr<ITfCategoryMgr> categories;
        const auto profile = CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr,
                                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&profiles));
        const auto category = CoCreateInstance(CLSID_TF_CategoryMgr, nullptr,
                                               CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&categories));
        if (install) {
            result = FAILED(profile) ? profile : category;
            if (SUCCEEDED(result)) {
                constexpr WCHAR name[] = L"Tatakikun";
                result = profiles->RegisterProfile(serviceId, profileLanguage, profileId,
                                                    name, ARRAYSIZE(name) - 1, nullptr, 0, 0,
                                                    nullptr, 0, TRUE, 0);
            }
            if (SUCCEEDED(result))
                result = categories->RegisterCategory(serviceId, GUID_TFCAT_TIP_KEYBOARD, serviceId);
        } else {
            const auto p = SUCCEEDED(profile) ? profiles->UnregisterProfile(serviceId, profileLanguage, profileId, 0) : profile;
            const auto c = SUCCEEDED(category) ? categories->UnregisterCategory(serviceId, GUID_TFCAT_TIP_KEYBOARD, serviceId) : category;
            result = FAILED(p) ? p : c;
        }
    }
    if (SUCCEEDED(initialized)) CoUninitialize();
    return result;
}
} // namespace

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) module = instance;
    return TRUE;
}

STDAPI DllGetClassObject(REFCLSID clsid, REFIID iid, void** object) {
    *object = nullptr;
    if (clsid != serviceId) return CLASS_E_CLASSNOTAVAILABLE;
    ComPtr<IClassFactory> factory;
    factory.Attach(new (std::nothrow) Factory);
    return factory ? factory->QueryInterface(iid, object) : E_OUTOFMEMORY;
}

STDAPI DllCanUnloadNow() {
    return objects == 0 ? S_OK : S_FALSE;
}

STDAPI DllRegisterServer() {
    try {
        auto result = RegisterClassPath();
        if (SUCCEEDED(result)) {
            result = RegisterProfile(true);
            if (FAILED(result)) {
                RegisterProfile(false);
                RegDeleteTreeW(HKEY_LOCAL_MACHINE, ClassKey().c_str());
            }
        }
        return result;
    } catch (...) { return E_FAIL; }
}

STDAPI DllUnregisterServer() {
    try {
        const auto registration = RegGetValueW(HKEY_LOCAL_MACHINE, ClassKey().c_str(), nullptr, RRF_RT_REG_SZ,
                                               nullptr, nullptr, nullptr);
        if (registration == ERROR_FILE_NOT_FOUND) return S_OK;
        if (registration != ERROR_SUCCESS) return HRESULT_FROM_WIN32(registration);
        const auto profile = RegisterProfile(false);
        const auto removed = RegDeleteTreeW(HKEY_LOCAL_MACHINE, ClassKey().c_str());
        if (removed != ERROR_SUCCESS && removed != ERROR_FILE_NOT_FOUND) return HRESULT_FROM_WIN32(removed);
        return profile;
    } catch (...) { return E_FAIL; }
}
