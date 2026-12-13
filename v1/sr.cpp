#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <string>
#include <unistd.h>

namespace fs = std::filesystem;

std::string trim(const std::string& s) {
  auto start = s.find_first_not_of(" \t\r\n\"'");
  if (start == std::string::npos) return "";
  auto end = s.find_last_not_of(" \t\r\n\"'");
  return s.substr(start, end - start + 1);
}

std::string to_lower(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](unsigned char c) { return std::tolower(c); });
  return s;
}

int main() {
  const fs::path output_dir = "v1";
  fs::create_directories(output_dir);

  // 1. 既存のシャードを読み込む (std::map なので自動でアルファベット順になる)
  std::map<char, std::map<std::string, std::string>> shards;
  for (char c = 'a'; c <= 'z'; ++c) {
    shards[c] = {};
  }
  shards['_'] = {};

  for (auto& [key, entries] : shards) {
    fs::path p = output_dir / (std::string(1, key) + ".yaml");
    if (fs::exists(p)) {
      std::ifstream ifs(p);
      std::string line;
      while (std::getline(ifs, line)) {
        auto pos = line.find(':');
        if (pos != std::string::npos && line[0] != '#') {
          std::string k = trim(line.substr(0, pos));
          std::string v = trim(line.substr(pos + 1));
          if (!k.empty() && !v.empty()) {
            entries[k] = v;
          }
        }
      }
    }
  }

  // 2. 一時ディレクトリ作成 & curl + tar でストリーム展開 (ディスクにtar.gzを保存しない)
  std::string tmp_dir = "/tmp/aqua-sync-" + std::to_string(::getpid());
  fs::create_directories(tmp_dir);

  std::cout << "Downloading and extracting aqua-registry...\n";
  const std::string url =
      "https://github.com"
      "/aquaproj/aqua-registry/archive/refs/heads/main.tar.gz";
  std::string cmd =
      "curl -fsSL '" + url + "' | tar -xzf - -C '" + tmp_dir + "'";

  if (std::system(cmd.c_str()) != 0) {
    std::cerr << "Error: Failed to download or extract archive.\n";
    fs::remove_all(tmp_dir);
    return 1;
  }

  // 解凍されたルートディレクトリを探す
  fs::path pkgs_dir;
  for (const auto& entry : fs::directory_iterator(tmp_dir)) {
    if (entry.is_directory()) {
      pkgs_dir = entry.path() / "pkgs";
      break;
    }
  }

  int added = 0;

  // 3. pkgs/<owner>/<repo>/registry.yaml を高速走査して github_release のみ抽出
  if (fs::exists(pkgs_dir)) {
    for (const auto& owner_entry : fs::directory_iterator(pkgs_dir)) {
      if (!owner_entry.is_directory()) continue;
      std::string default_owner = owner_entry.path().filename().string();

      for (const auto& repo_entry : fs::directory_iterator(owner_entry.path())) {
        if (!repo_entry.is_directory()) continue;
        fs::path reg_file = repo_entry.path() / "registry.yaml";
        if (!fs::exists(reg_file)) continue;

        std::string default_repo = repo_entry.path().filename().string();
        std::ifstream ifs(reg_file);
        std::string line, pkg_type, repo_owner, repo_name;

        while (std::getline(ifs, line)) {
          std::string t = trim(line);
          if (pkg_type.empty() && t.starts_with("type:")) {
            pkg_type = trim(t.substr(5));
          } else if (repo_owner.empty() && t.starts_with("repo_owner:")) {
            repo_owner = trim(t.substr(11));
          } else if (repo_name.empty() && t.starts_with("repo_name:")) {
            repo_name = trim(t.substr(10));
          }
          if (!pkg_type.empty() && !repo_owner.empty() && !repo_name.empty()) {
            break;
          }
        }

        if (pkg_type == "github_release") {
          std::string owner = repo_owner.empty() ? default_owner : repo_owner;
          std::string repo = repo_name.empty() ? default_repo : repo_name;
          std::string alias = to_lower(repo);

          if (!alias.empty()) {
            char first = alias[0];
            char shard_key = (first >= 'a' && first <= 'z') ? first : '_';

            // 既存エントリを優先し、未登録のみ追加
            if (shards[shard_key].find(alias) == shards[shard_key].end()) {
              shards[shard_key][alias] = "gh:" + owner + "/" + repo;
              added++;
            }
          }
        }
      }
    }
  }

  // 一時ディレクトリを即削除
  fs::remove_all(tmp_dir);

  // 4. 書き出し
  for (const auto& [key, entries] : shards) {
    fs::path p = output_dir / (std::string(1, key) + ".yaml");
    std::ofstream ofs(p);
    for (const auto& [k, v] : entries) {
      ofs << k << ": " << v << "\n";
    }
  }

  std::cout << "完了: github_release のみ " << added << " 件追加しました。\n";
  return 0;
}

