#pragma once
#include <windows.h>
#include <msctf.h>

extern const CLSID serviceId;
extern const GUID profileId;
inline constexpr LANGID profileLanguage = MAKELANGID(LANG_ENGLISH, SUBLANG_ENGLISH_US);
void AddDllObject();
void ReleaseDllObject();
HRESULT CreateService(REFIID iid, void** result);
