// Native Windows player. Tool acquisition is a separate, opt-in operation.
#include <windows.h>
#include <bcrypt.h>
#include <shellapi.h>
#include <string>
#include <vector>
#include "player_config.h"

using std::wstring;

static bool matches(const wstring &path, const unsigned char (&expected)[32]) {
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                              OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    BCRYPT_HASH_HANDLE hash = nullptr;
    bool ok = BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr, 0, 0) >= 0;
    std::vector<unsigned char> buffer(256 * 1024);
    while (ok) {
        DWORD count = 0;
        ok = ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &count, nullptr);
        if (!ok || !count) break;
        ok = BCryptHashData(hash, buffer.data(), count, 0) >= 0;
    }
    unsigned char digest[sizeof(expected)] = {};
    ok = ok && BCryptFinishHash(hash, digest, sizeof(digest), 0) >= 0 &&
         memcmp(digest, expected, sizeof(expected)) == 0;
    if (hash) BCryptDestroyHash(hash);
    CloseHandle(file);
    return ok;
}

static void run(bool check) {
    std::vector<wchar_t> buffer(32768);
    DWORD length = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (!length || length >= buffer.size()) throw L"Cannot locate Play.exe.";
    const wstring self(buffer.data(), length);
    const wstring app = self.substr(0, self.find_last_of(L'\\')) + L"\\app";
    const wstring runtime = app + L"\\.runtime\\";
    const wstring engine = runtime + enginePath;
    // Hold the same exclusive lock as the installer until Godot takes over.
    HANDLE lock = CreateFileW((runtime + L"setup.lock").c_str(), GENERIC_READ | GENERIC_WRITE,
                              0, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (lock == INVALID_HANDLE_VALUE)
        throw L"Extract the ZIP to a writable folder. Wait for any setup or update to finish.";
    if (GetFileAttributesW((runtime + L"update.pending").c_str()) != INVALID_FILE_ATTRIBUTES ||
            GetLastError() != ERROR_FILE_NOT_FOUND)
        throw L"Update interrupted. Restore this folder with Update.cmd from a separate ZIP.";
    if (!matches(engine, engineHash) || !matches(runtime + manifestPath, manifestHash) ||
            !matches(runtime + helperPath, helperHash) || !matches(app + classPath, classHash) ||
            !matches(app + L"\\tools\\runtime.json", specHash) ||
            !matches(app + L"\\tools\\import_format.json", formatHash) ||
            GetFileAttributesW((app + L"\\project.godot").c_str()) == INVALID_FILE_ATTRIBUTES)
        throw L"Missing or changed player files. Extract the complete Base ZIP to a new folder.";
    if (check) return;

    // Allow the importer to find libraries registered by a non-default Steam install.
    DWORD bytes = static_cast<DWORD>(buffer.size() * sizeof(wchar_t));
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Valve\\Steam", L"SteamPath", RRF_RT_REG_SZ,
                     nullptr, buffer.data(), &bytes) == ERROR_SUCCESS)
        SetEnvironmentVariableW(L"DAIKOUKAI2_STEAM_ROOT", buffer.data());

    const wstring tools = runtime + toolsPath;
    length = GetEnvironmentVariableW(L"PATH", buffer.data(), static_cast<DWORD>(buffer.size()));
    if (length >= buffer.size() ||
            !SetEnvironmentVariableW(L"PATH", (tools + L";" + wstring(buffer.data(), length)).c_str()) ||
            !SetEnvironmentVariableW(L"DAIKOUKAI2_PYTHON", (tools + L"\\python.exe").c_str()) ||
            !SetEnvironmentVariableW(L"DAIKOUKAI2_SOUNDFONT", (tools + L"\\" + bankName).c_str()) ||
            !SetEnvironmentVariableW(L"OPENBLAS_NUM_THREADS", L"1") ||
            !SetEnvironmentVariableW(L"OMP_NUM_THREADS", L"1"))
        throw L"Unable to set the private player environment.";

    wstring command = L"\"" + engine + L"\" --path .";
    STARTUPINFOW startup = {};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION child = {};
    if (!CreateProcessW(engine.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr,
                        app.c_str(), &startup, &child))
        throw L"Could not start Godot. Check the extracted files and Windows permissions.";
    CloseHandle(child.hThread);
    CloseHandle(child.hProcess);
    CloseHandle(lock);
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
    int count = 0;
    LPWSTR *args = CommandLineToArgvW(GetCommandLineW(), &count);
    if (!args) return 1;
    bool check = count == 2 && wcscmp(args[1], L"-Check") == 0;
    LocalFree(args);
    if (count != 1 && !check) return 1;
    try {
        run(check);
        return 0;
    } catch (const wchar_t *message) {
        if (!check) MessageBoxW(nullptr, message, L"Daikoukai2 Starter", MB_ICONERROR);
        return 1;
    }
}
