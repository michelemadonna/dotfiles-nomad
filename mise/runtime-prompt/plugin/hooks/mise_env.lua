local catalog = require("catalog")
local discovery = catalog.discovery
local cmd = require("cmd")
local file = require("file")
local json = require("json")
local windows = RUNTIME.osType == "windows"
local macos = RUNTIME.osType == "darwin"
local sep = windows and ";" or ":"
local transport = "dotsh-discovery-v1:"
local context = "dotsh-context-v3:"
local version_pattern = "%f[%d](%d+%.%d+[%w.+-]*)"
local version_value = "^[%w][%w.+_%-]*$"

local function stat(path)
    local ok, info = pcall(file.stat, path)
    return ok and info or nil
end

local function normalized(path)
    path = path:gsub("\\", "/"):gsub("/+", "/"):gsub("/$", "")
    if macos and (path:match("^/var/") or path:match("^/tmp/")) then
        path = "/private" .. path
    end
    return windows and path:lower() or path
end

local function under(path, root)
    return root ~= "" and (path == root or path:sub(1, #root + 1) == root .. "/")
end

local function in_roots(path, roots)
    for _, root in ipairs(roots) do
        if under(path, root) then return true end
    end
    return false
end

local function absolute(path)
    return path and (path:sub(1, 1) == "/" or path:match("^%a:[/\\]") or path:match("^\\\\"))
end

local function parent(path)
    local directory = windows and path:match("^(.*)[/\\][^/\\]+$") or path:match("^(.*)/[^/]+$")
    if directory == "" then return "/" end
    if windows and directory and directory:match("^%a:$") then return directory .. "\\" end
    return directory
end

local function is_config_file(path)
    local info = stat(path)
    if not info then return false end
    if info.is_file then return true end
    if not info.is_symlink then return false end
    local ok, exists = pcall(file.exists, path)
    return ok and exists and not stat(path .. "/")
end

local function find_project(cwd, home)
    local home_path = normalized(home)
    while absolute(cwd) and normalized(cwd) ~= home_path do
        if is_config_file(file.join_path(cwd, "mise.toml"))
            or is_config_file(file.join_path(cwd, ".tool-versions")) then
            return cwd
        end
        cwd = parent(cwd)
    end
end

local function read(path)
    local handle = io.open(path, "rb")
    if not handle then return nil end
    local content = handle:read(16384)
    handle:close()
    return content
end

local function cache_path(key)
    local hash = 5381
    for index = 1, #key do
        hash = (hash * 33 + key:byte(index)) % 4294967296
    end
    return file.join_path(RUNTIME.cacheDirPath, string.format("v1-%08x", hash))
end

local function store(path, content)
    local scratch = os.tmpname()
    local handle = io.open(scratch, "wb")
    if not handle then return end
    local written = handle:write(content)
    local closed = handle:close()
    if written and closed then
        pcall(file.move, scratch, path)
    end
    os.remove(scratch)
end

local function path_entry(executable, directories, managed_roots, use_managed)
    for _, directory in ipairs(directories) do
        local path = file.join_path(directory, executable)
        local lower = normalized(path)
        local is_managed = false
        for _, root in ipairs(managed_roots) do
            if under(lower, root) then
                is_managed = true
                break
            end
        end
        if (use_managed or not is_managed)
            and not lower:find("/shims/", 1, true)
            and not (windows and lower:find("/microsoft/windowsapps/", 1, true))
            and not (macos and (
                lower == "/usr/bin/java" or lower == "/usr/bin/javac"
                or lower == "/usr/bin/python3" or lower == "/usr/bin/swift"
            )) then
            local info = stat(path)
            local valid_link = false
            if info and info.is_symlink then
                local ok, exists = pcall(file.exists, path)
                valid_link = ok and exists
            end
            if info and (valid_link or (info.is_file and (windows
                or (info.mode and info.mode:sub(-3):find("[1357]"))))) then
                return path, info
            end
        end
    end
end

local function find_executable(executable, directories, managed_roots, use_managed)
    if not windows then
        return path_entry(executable, directories, managed_roots, use_managed)
    end
    return path_entry(executable .. ".exe", directories, managed_roots, use_managed)
end

local function directory_entries(path)
    local ok, entries = pcall(file.list, path)
    if not ok then return false end
    local names = {}
    for _, entry in ipairs(entries) do
        local name = entry:match("[^/\\]+$")
        if name then names[normalized(name)] = true end
    end
    return names
end

local function project_marker(entry, roots, watched, listings, stat_cache)
    for _, root in ipairs(roots) do
        for _, marker in ipairs(entry.markers or {}) do
            local base = marker:match("^[^/]+")
            local listing = listings[root]
            if not listing or listing[normalized(base)] then
                local path = file.join_path(root, marker)
                local exists = stat_cache[path]
                if exists == nil then
                    exists = (listing and base == marker) or stat(path) ~= nil
                    stat_cache[path] = exists
                end
                if exists then
                    watched[path] = true
                    return root
                end
            end
        end
    end
end

local function call_version(executable, arguments, cwd, capture_stderr, probe_path)
    local runner = {executable}
    local final_argument = arguments[#arguments]
    if capture_stderr and windows then
        local system_root = os.getenv("SystemRoot")
        local command = '"' .. executable .. '"'
        if not absolute(system_root) or executable:find('[%%!&|<>%^"\r\n]') then return nil end
        for _, arg in ipairs(arguments) do
            if arg:find('[%%!&|<>%^"\r\n]') then return nil end
            command = command .. ' "' .. arg .. '"'
        end
        runner = {file.join_path(system_root, "System32", "cmd.exe"), "/d", "/v:off", "/c"}
        final_argument = command .. " 2>&1"
    else
        if capture_stderr then
            runner = {"/bin/sh", "-c", 'exec "$@" 2>&1', "dotsh-version", executable}
        end
        -- Mise appends the command string as the last argument to the selected program.
        for index = 1, #arguments - 1 do
            runner[#runner + 1] = arguments[index]
        end
    end
    local ok, output = pcall(cmd.exec, final_argument, {
        shell = runner,
        cwd = cwd,
        timeout = 0.250,
        env = {PATH = probe_path, NO_COLOR = "1", LC_ALL = "C", DOTNET_CLI_TELEMETRY_OPTOUT = "1", GOTOOLCHAIN = "local"},
    })
    return ok and output or nil
end

local function probe(identifier, entry, executable, info, arguments, cwd, project, script, probe_path)
    local program = table.concat({identifier, executable, project and cwd or "", script or ""}, "\n")
    local key = table.concat({program, tostring(info.modified), tostring(info.size),
        table.concat(arguments, " ")}, "\n")
    local path = cache_path(program)
    local contents = read(path)
    if contents and contents:sub(1, #key + 1) == key .. "\n" then
        local stamp, version = contents:sub(#key + 2):match("^(%d+)\n([^\r\n]*)$")
        if stamp then
            local age = os.time() - tonumber(stamp)
            local ttl = version == "" and 30 or ((info.is_symlink or script or project) and 300 or 86400)
            if age >= 0 and age < ttl and (version == "" or version:match(version_value)) then
                return version ~= "" and version or nil
            end
        end
    end
    local output = call_version(executable, arguments, cwd, entry.stderr, probe_path)
    local version = output and output:match(entry.pattern or version_pattern)
    if not version or #version > 96 or not version:match(version_value) then version = "" end
    store(path, key .. "\n" .. os.time() .. "\n" .. version)
    return version ~= "" and version or nil
end

local function get_version(identifier, entry, root, trusted, home, directories, managed_roots, watched)
    if entry.metadata and root then
        local path = file.join_path(root, entry.metadata)
        local text = read(path)
        local version = text and text:match(entry.pattern)
        if version and version:match(version_value) then return version end
    end
    if entry.project_probe and (not root or not in_roots(normalized(root), trusted)) then return nil end

    local cwd = entry.project_probe and root or home
    local probe_path = table.concat(directories, sep)
    if root and entry.js and in_roots(normalized(root), trusted) then
        local script = file.join_path(root, entry.js)
        watched[script] = true
        local script_info = stat(script)
        local node, node_info = find_executable("node", directories, managed_roots, true)
        if script_info and node then
            local arguments = {script}
            for _, argument in ipairs(entry.args) do arguments[#arguments + 1] = argument end
            local version = probe(identifier, entry, node, node_info, arguments, root, true, script, probe_path)
            if version then return version end
        end
    end
    for _, bin in ipairs(entry.bins or {}) do
        local executable, info = find_executable(bin, directories, managed_roots, entry.project_probe)
        if executable then
            watched[executable] = true
            local version = probe(identifier, entry, executable, info, entry.args, cwd, entry.project_probe, nil, probe_path)
            if version then return version end
        end
    end
end

function PLUGIN:MiseEnv(ctx)
    local home = os.getenv("HOME") or os.getenv("USERPROFILE") or ctx.config_root
    local safe = (os.getenv("MISE_SAFE") or ""):lower()
    if safe == "1" or safe == "true" then return {} end
    local input = os.getenv("DOTSH_RUNTIMES") or ""
    if input:sub(1, #context) ~= context then return {} end
    local ok, payload = pcall(json.decode, input:sub(#context + 1))
    if not ok or type(payload) ~= "table" or type(payload[1]) ~= "string"
        or type(payload[2]) ~= "table" or type(payload[3]) ~= "table" then
        return {}
    end
    local cwd = payload[1]
    local project_dir = find_project(cwd, home)
    if not project_dir then return {} end
    if ctx.options.probe == false then
        return {{ key = "DOTSH_RUNTIMES", value = transport }}
    end
    local managed, system, trusted = {}, {}, {}
    for _, name in ipairs(payload[2]) do
        if type(name) == "string" then managed[catalog.aliases[name] or name] = true end
    end
    for _, name in ipairs(payload[3]) do
        if type(name) == "string" then system[catalog.aliases[name] or name] = true end
    end

    local project_root = os.getenv("MISE_PROJECT_ROOT")
    if absolute(project_root) then trusted[#trusted + 1] = normalized(project_root) end
    for entry in (os.getenv("MISE_TRUSTED_CONFIG_PATHS") or ""):gmatch("[^" .. sep .. "]+") do
        local path = entry
        if path:match("^~[/\\]") then path = file.join_path(home, path:sub(3)) end
        local info = absolute(path) and stat(path)
        if info and info.is_dir then trusted[#trusted + 1] = normalized(path) end
    end
    local paths, roots, watched, listings, stat_cache, output = {}, {}, {}, {}, {}, {}
    local data = os.getenv("MISE_DATA_DIR")
        or file.join_path(os.getenv("XDG_DATA_HOME") or file.join_path(home, ".local", "share"), "mise")
    local managed_roots = {
        normalized(os.getenv("MISE_INSTALLS_DIR") or file.join_path(data, "installs")),
        normalized(os.getenv("MISE_SHIMS_DIR") or file.join_path(data, "shims")),
        normalized(os.getenv("MISE_SYSTEM_DATA_DIR") or "/usr/local/share/mise"),
    }
    local repo_root
    while absolute(cwd) and normalized(cwd) ~= normalized(home) and normalized(cwd) ~= "" do
        roots[#roots + 1] = cwd
        listings[cwd] = directory_entries(cwd)
        watched[cwd] = true
        if stat(file.join_path(cwd, ".git")) or normalized(cwd) == normalized(project_root or "") then
            repo_root = normalized(cwd)
            break
        end
        cwd = parent(cwd)
    end

    local identifiers, marker_roots = {}, {}
    local config_scope = normalized(project_dir)
    local project_scope = repo_root or config_scope
    for identifier, entry in pairs(discovery) do
        identifiers[#identifiers + 1] = identifier
        if not entry.runtime then
            local root = project_marker(entry, roots, watched, listings, stat_cache)
            if root then
                marker_roots[identifier] = root
                local marker_scope = normalized(root)
                if not repo_root and under(project_scope, marker_scope) then
                    project_scope = marker_scope
                end
            end
        end
    end
    table.sort(identifiers)

    for entry in (os.getenv("PATH") or ""):gmatch("[^" .. sep .. "]+") do
        local path = entry:gsub('^"(.*)"$', "%1")
        local path_key = normalized(path)
        local project_path = under(path_key, project_scope) or under(path_key, config_scope)
        if absolute(path) and (not project_path or in_roots(path_key, trusted)) then
            paths[#paths + 1] = path
            watched[path] = true
        end
    end

    for _, identifier in ipairs(identifiers) do
        local entry = discovery[identifier]
        local root = marker_roots[identifier]
        if not managed[identifier] and (system[identifier] or root) then
            local version = get_version(identifier, entry, root, trusted, home, paths, managed_roots, watched)
            if version then output[#output + 1] = identifier .. "=" .. version end
        end
    end
    local watch_files = {}
    for path in pairs(watched) do watch_files[#watch_files + 1] = path end
    table.sort(watch_files)
    return {
        env = {{ key = "DOTSH_RUNTIMES", value = transport .. table.concat(output, "|") }},
        watch_files = watch_files,
    }
end
