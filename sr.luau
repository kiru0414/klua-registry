--!strict
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")

local OUTPUT_DIR = "v1"
if not fs.isDir(OUTPUT_DIR) then
	fs.writeDir(OUTPUT_DIR)
end

-- 1. 既存のシャードを読み込み
local shards: { [string]: { [string]: string } } = {}
for c = string.byte("a"), string.byte("z") do
	shards[string.char(c)] = {}
end
shards["_"] = {}

for key, map in shards do
	local path = OUTPUT_DIR .. "/" .. key .. ".yaml"
	if fs.isFile(path) then
		local content = fs.readFile(path)
		local parsed = serde.decode("yaml", content)
		if type(parsed) == "table" then
			for k, v in parsed do
				if type(k) == "string" and type(v) == "string" then
					map[k] = v
				end
			end
		end
	end
end

-- 2. aqua-registry のアーカイブをメモリに取得
local archiveUrl = "https://github.com" .. "/aquaproj/aqua-registry/archive/refs/heads/main.tar.gz"
print("Downloading aqua-registry...")
local res = net.request({
	url = archiveUrl,
	method = "GET",
})
assert(res.ok, "Download failed: " .. tostring(res.statusCode))

-- 3. macOS対応の一時ディレクトリ（/tmp）に展開してYAMLをパース
local id = tostring(math.floor(os.clock() * 100000))
local tmpTar = "/tmp/aqua-sync-" .. id .. ".tar.gz"
local tmpDir = "/tmp/aqua-sync-" .. id

fs.writeFile(tmpTar, res.body)
fs.writeDir(tmpDir)

local tarResult = process.exec("tar", { "-xzf", tmpTar, "-C", tmpDir })
fs.removeFile(tmpTar)
assert(tarResult.ok, "tar extraction failed: " .. tarResult.stderr)

local entries = fs.readDir(tmpDir)
assert(#entries > 0, "Extracted directory is empty")
local rootDir = tmpDir .. "/" .. entries[1]
local pkgsDir = rootDir .. "/pkgs"

local added = 0

-- pkgs/<owner>/<repo>/registry.yaml を走査
if fs.isDir(pkgsDir) then
	for _, owner in fs.readDir(pkgsDir) do
		local ownerPath = pkgsDir .. "/" .. owner
		if not fs.isDir(ownerPath) then
			continue
		end

		for _, repo in fs.readDir(ownerPath) do
			local regFile = ownerPath .. "/" .. repo .. "/registry.yaml"
			if not fs.isFile(regFile) then
				continue
			end

			local ok, data = pcall(function()
				return serde.decode("yaml", fs.readFile(regFile))
			end)

			if ok and type(data) == "table" and type(data.packages) == "table" then
				local pkg = data.packages[1]
				if type(pkg) == "table" and pkg.type == "github_release" then
					local repoOwner = pkg.repo_owner or owner
					local repoName = pkg.repo_name or repo
					local alias = string.lower(repoName)

					local first = string.sub(alias, 1, 1)
					local shardKey = if string.match(first, "[a-z]") then first else "_"

					if not shards[shardKey][alias] then
						shards[shardKey][alias] = "gh:" .. repoOwner .. "/" .. repoName
						added += 1
					end
				end
			end
		end
	end
end

-- 一時ディレクトリを即座に削除
fs.removeDir(tmpDir)

-- 4. アルファベット順にソートして書き出し
for key, map in shards do
	local keys: { string } = {}
	for k in map do
		table.insert(keys, k)
	end
	table.sort(keys)

	local lines: { string } = {}
	for _, k in keys do
		table.insert(lines, k .. ": " .. map[k])
	end

	local outContent = if #lines > 0 then table.concat(lines, "\n") .. "\n" else ""
	fs.writeFile(OUTPUT_DIR .. "/" .. key .. ".yaml", outContent)
end

print("完了: github_release のみ " .. tostring(added) .. " 件追加しました")

