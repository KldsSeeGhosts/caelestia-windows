// Adapted from Microsoft's SampleV2CredentialProvider. See LICENSE.microsoft.
#include <windows.h>
#include <initguid.h>
#include <credentialprovider.h>
#include <ntsecapi.h>
#include <propkey.h>
#include <shlguid.h>
#include <shlwapi.h>
#include <strsafe.h>
#include <wincred.h>
#include <wrl.h>
#include <memory>

using namespace Microsoft::WRL;
namespace {
constexpr CLSID providerId = {0x2d47cc95, 0xf054, 0x4423, {0xa3,0x0a,0x24,0x82,0x4e,0xcc,0xfa,0x91}};
HINSTANCE module;
LONG references;
struct Lifetime {
    Lifetime() { InterlockedIncrement(&references); }
    ~Lifetime() { InterlockedDecrement(&references); }
};

enum Field : DWORD { Logo, Label, Heading, Password, Submit, Count };
struct FieldInfo {
    CREDENTIAL_PROVIDER_FIELD_TYPE type;
    PCWSTR label;
    GUID purpose;
    CREDENTIAL_PROVIDER_FIELD_STATE state;
};
const FieldInfo fields[Count] = {
    {CPFT_TILE_IMAGE, L"Caelestia", CPFG_CREDENTIAL_PROVIDER_LOGO, CPFS_DISPLAY_IN_BOTH},
    {CPFT_SMALL_TEXT, L"Caelestia", CPFG_CREDENTIAL_PROVIDER_LABEL, CPFS_HIDDEN},
    {CPFT_LARGE_TEXT, L"Caelestia", {}, CPFS_DISPLAY_IN_BOTH},
    {CPFT_PASSWORD_TEXT, L"Password", {}, CPFS_DISPLAY_IN_SELECTED_TILE},
    {CPFT_SUBMIT_BUTTON, L"Submit", {}, CPFS_DISPLAY_IN_SELECTED_TILE}
};

HRESULT negotiatePackage(ULONG* package) {
    HANDLE handle;
    NTSTATUS status = LsaConnectUntrusted(&handle);
    if (status != 0) return HRESULT_FROM_NT(status);
    char name[] = "Negotiate";
    LSA_STRING auth{sizeof(name) - 1, sizeof(name), name};
    status = LsaLookupAuthenticationPackage(handle, &auth, package);
    LsaDeregisterLogonProcess(handle);
    return status == 0 ? S_OK : HRESULT_FROM_NT(status);
}

// Winlogon expects byte offsets instead of pointers, and no string terminators.
HRESULT pack(CREDENTIAL_PROVIDER_USAGE_SCENARIO scenario, PCWSTR domain, PCWSTR user,
             PCWSTR protectedPassword, CREDENTIAL_PROVIDER_CREDENTIAL_SERIALIZATION* result) {
    HRESULT hr = negotiatePackage(&result->ulAuthenticationPackage);
    if (FAILED(hr)) return hr;
    using Unlock = KERB_INTERACTIVE_UNLOCK_LOGON;
    const DWORD size = sizeof(Unlock) + static_cast<DWORD>(
        (wcslen(domain) + wcslen(user) + wcslen(protectedPassword)) * sizeof(WCHAR));
    auto bytes = static_cast<BYTE*>(CoTaskMemAlloc(size));
    if (!bytes) return E_OUTOFMEMORY;
    ZeroMemory(bytes, sizeof(Unlock));
    auto& logon = reinterpret_cast<Unlock*>(bytes)->Logon;
    logon.MessageType = scenario == CPUS_LOGON ? KerbInteractiveLogon : KerbWorkstationUnlockLogon;
    size_t offset = sizeof(Unlock);
    auto append = [&](UNICODE_STRING& field, PCWSTR value) {
        field.Length = field.MaximumLength = static_cast<USHORT>(wcslen(value) * sizeof(WCHAR));
        field.Buffer = reinterpret_cast<PWSTR>(offset);
        CopyMemory(bytes + offset, value, field.Length);
        offset += field.Length;
    };
    append(logon.LogonDomainName, domain);
    append(logon.UserName, user);
    append(logon.Password, protectedPassword);
    result->rgbSerialization = bytes;
    result->cbSerialization = size;
    result->clsidCredentialProvider = providerId;
    return S_OK;
}

struct Secret {
    WCHAR text[CRED_MAX_CREDENTIAL_BLOB_SIZE + 1]{};
    void clear() { SecureZeroMemory(text, sizeof(text)); }
    ~Secret() { clear(); }
};

class Tile final : public RuntimeClass<RuntimeClassFlags<ClassicCom>,
                                      ChainInterfaces<ICredentialProviderCredential2, ICredentialProviderCredential>> {
    Lifetime lifetime;
    ComPtr<ICredentialProviderCredentialEvents> events;
    CREDENTIAL_PROVIDER_USAGE_SCENARIO scenario{};
    PWSTR sid = nullptr;
    PWSTR qualified = nullptr;
    PWSTR username = nullptr;
    WCHAR heading[300]{};
    Secret password;

    void reset() {
        password.clear();
        if (events) events->SetFieldString(this, Password, L"");
    }
public:
    ~Tile() override {
        CoTaskMemFree(sid);
        CoTaskMemFree(qualified);
    }
    HRESULT initialize(ICredentialProviderUser* user, CREDENTIAL_PROVIDER_USAGE_SCENARIO usage) {
        scenario = usage;
        HRESULT hr = user->GetSid(&sid);
        if (FAILED(hr)) return hr;
        hr = user->GetStringValue(PKEY_Identity_QualifiedUserName, &qualified);
        if (FAILED(hr)) return hr;
        username = wcschr(qualified, L'\\');
        if (!username || username == qualified || !username[1] || wcslen(qualified) > 256) return E_INVALIDARG;
        *username++ = 0;
        return StringCchPrintfW(heading, ARRAYSIZE(heading), L"Caelestia \u00b7 %s", username);
    }
    IFACEMETHODIMP GetUserSid(PWSTR* value) override { return SHStrDupW(sid, value); }
    IFACEMETHODIMP Advise(ICredentialProviderCredentialEvents* sink) override { events = sink; return S_OK; }
    IFACEMETHODIMP UnAdvise() override { events.Reset(); password.clear(); return S_OK; }
    IFACEMETHODIMP SetSelected(BOOL* automatic) override { *automatic = FALSE; return S_OK; }
    IFACEMETHODIMP SetDeselected() override { reset(); return S_OK; }
    IFACEMETHODIMP GetFieldState(DWORD id, CREDENTIAL_PROVIDER_FIELD_STATE* state,
                                 CREDENTIAL_PROVIDER_FIELD_INTERACTIVE_STATE* interactive) override {
        if (id >= Count) return E_INVALIDARG;
        *state = fields[id].state;
        *interactive = id == Password ? CPFIS_FOCUSED : CPFIS_NONE;
        return S_OK;
    }
    IFACEMETHODIMP GetStringValue(DWORD id, PWSTR* value) override {
        if (id == Heading) return SHStrDupW(heading, value);
        if (id == Password) return SHStrDupW(password.text, value);
        if (id == Label) return SHStrDupW(L"Caelestia", value);
        return E_INVALIDARG;
    }
    IFACEMETHODIMP SetStringValue(DWORD id, PCWSTR value) override {
        if (id != Password) return E_INVALIDARG;
        password.clear();
        if (wcslen(value) >= ARRAYSIZE(password.text)) return E_INVALIDARG;
        return StringCchCopyW(password.text, ARRAYSIZE(password.text), value);
    }
    IFACEMETHODIMP GetBitmapValue(DWORD id, HBITMAP* bitmap) override {
        if (id != Logo) return E_INVALIDARG;
        auto icon = static_cast<HICON>(LoadImageW(module, MAKEINTRESOURCE(101), IMAGE_ICON, 64, 64, 0));
        if (!icon) return E_FAIL;
        ICONINFO info{};
        BOOL ok = GetIconInfo(icon, &info);
        DestroyIcon(icon);
        DeleteObject(info.hbmMask);
        *bitmap = info.hbmColor;
        return ok && *bitmap ? S_OK : E_FAIL;
    }
    IFACEMETHODIMP GetSubmitButtonValue(DWORD id, DWORD* adjacent) override {
        *adjacent = Password;
        return id == Submit ? S_OK : E_INVALIDARG;
    }
    IFACEMETHODIMP GetCheckboxValue(DWORD, BOOL*, PWSTR*) override { return E_NOTIMPL; }
    IFACEMETHODIMP SetCheckboxValue(DWORD, BOOL) override { return E_NOTIMPL; }
    IFACEMETHODIMP GetComboBoxValueCount(DWORD, DWORD*, DWORD*) override { return E_NOTIMPL; }
    IFACEMETHODIMP GetComboBoxValueAt(DWORD, DWORD, PWSTR*) override { return E_NOTIMPL; }
    IFACEMETHODIMP SetComboBoxSelectedValue(DWORD, DWORD) override { return E_NOTIMPL; }
    IFACEMETHODIMP CommandLinkClicked(DWORD) override { return E_NOTIMPL; }
    IFACEMETHODIMP GetSerialization(CREDENTIAL_PROVIDER_GET_SERIALIZATION_RESPONSE* response,
            CREDENTIAL_PROVIDER_CREDENTIAL_SERIALIZATION* result, PWSTR* text,
            CREDENTIAL_PROVIDER_STATUS_ICON* icon) override {
        *response = CPGSR_NO_CREDENTIAL_NOT_FINISHED;
        *result = {};
        *text = nullptr;
        *icon = CPSI_NONE;
        Secret encrypted;
        DWORD capacity = ARRAYSIZE(encrypted.text);
        if (password.text[0] && !CredProtectW(FALSE, password.text,
                static_cast<DWORD>(wcslen(password.text) + 1), encrypted.text, &capacity, nullptr)) {
            HRESULT hr = HRESULT_FROM_WIN32(GetLastError());
            reset();
            return hr;
        }
        password.clear();
        HRESULT hr = pack(scenario, qualified, username, encrypted.text, result);
        if (SUCCEEDED(hr)) *response = CPGSR_RETURN_CREDENTIAL_FINISHED;
        else reset();
        return hr;
    }
    IFACEMETHODIMP ReportResult(NTSTATUS, NTSTATUS, PWSTR* text, CREDENTIAL_PROVIDER_STATUS_ICON* icon) override {
        *text = nullptr;
        *icon = CPSI_NONE;
        reset();
        return S_OK;
    }
};

class Provider final : public RuntimeClass<RuntimeClassFlags<ClassicCom>,
                                           ICredentialProvider, ICredentialProviderSetUserArray> {
    Lifetime lifetime;
    CREDENTIAL_PROVIDER_USAGE_SCENARIO scenario{};
    std::unique_ptr<ComPtr<Tile>[]> tiles;
    DWORD count = 0;
public:
    IFACEMETHODIMP SetUsageScenario(CREDENTIAL_PROVIDER_USAGE_SCENARIO usage, DWORD) override {
        if (usage != CPUS_LOGON && usage != CPUS_UNLOCK_WORKSTATION) return E_NOTIMPL;
        scenario = usage;
        return S_OK;
    }
    IFACEMETHODIMP SetUserArray(ICredentialProviderUserArray* users) override {
        count = 0;
        DWORD size = 0;
        HRESULT hr = users->GetCount(&size);
        if (FAILED(hr)) return hr;
        tiles.reset(new (std::nothrow) ComPtr<Tile>[size]);
        if (!tiles) return E_OUTOFMEMORY;
        for (DWORD i = 0; i < size; ++i) {
            ComPtr<ICredentialProviderUser> user;
            GUID identity;
            if (FAILED(users->GetAt(i, &user)) || FAILED(user->GetProviderID(&identity))
                || identity != Identity_LocalUserProvider) continue;
            auto tile = Make<Tile>();
            if (!tile) return E_OUTOFMEMORY;
            if (SUCCEEDED(tile->initialize(user.Get(), scenario))) tiles[count++] = tile;
        }
        return S_OK;
    }
    IFACEMETHODIMP SetSerialization(const CREDENTIAL_PROVIDER_CREDENTIAL_SERIALIZATION*) override { return E_NOTIMPL; }
    IFACEMETHODIMP Advise(ICredentialProviderEvents*, UINT_PTR) override { return S_OK; }
    IFACEMETHODIMP UnAdvise() override { return S_OK; }
    IFACEMETHODIMP GetFieldDescriptorCount(DWORD* size) override { *size = Count; return S_OK; }
    IFACEMETHODIMP GetFieldDescriptorAt(DWORD id, CREDENTIAL_PROVIDER_FIELD_DESCRIPTOR** result) override {
        if (id >= Count) return E_INVALIDARG;
        using Descriptor = CREDENTIAL_PROVIDER_FIELD_DESCRIPTOR;
        auto desc = static_cast<Descriptor*>(CoTaskMemAlloc(sizeof(Descriptor)));
        if (!desc) return E_OUTOFMEMORY;
        *desc = {id, fields[id].type, nullptr, fields[id].purpose};
        HRESULT hr = SHStrDupW(fields[id].label, &desc->pszLabel);
        if (FAILED(hr)) CoTaskMemFree(desc);
        else *result = desc;
        return hr;
    }
    IFACEMETHODIMP GetCredentialCount(DWORD* size, DWORD* selected, BOOL* automatic) override {
        *size = count;
        *selected = CREDENTIAL_PROVIDER_NO_DEFAULT;
        *automatic = FALSE;
        return S_OK;
    }
    IFACEMETHODIMP GetCredentialAt(DWORD index, ICredentialProviderCredential** tile) override {
        return index < count ? tiles[index].CopyTo(tile) : E_INVALIDARG;
    }
};

class Factory final : public RuntimeClass<RuntimeClassFlags<ClassicCom>, IClassFactory> {
    Lifetime lifetime;
public:
    IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID iid, void** result) override {
        *result = nullptr;
        if (outer) return CLASS_E_NOAGGREGATION;
        auto provider = Make<Provider>();
        return provider ? provider->QueryInterface(iid, result) : E_OUTOFMEMORY;
    }
    IFACEMETHODIMP LockServer(BOOL lock) override {
        InterlockedExchangeAdd(&references, lock ? 1 : -1);
        return S_OK;
    }
};
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) module = instance;
    return TRUE;
}
STDAPI DllCanUnloadNow() {
    return InterlockedCompareExchange(&references, 0, 0) == 0 ? S_OK : S_FALSE;
}
STDAPI DllGetClassObject(REFCLSID id, REFIID iid, void** result) {
    *result = nullptr;
    if (id != providerId) return CLASS_E_CLASSNOTAVAILABLE;
    auto factory = Make<Factory>();
    return factory ? factory->QueryInterface(iid, result) : E_OUTOFMEMORY;
}
