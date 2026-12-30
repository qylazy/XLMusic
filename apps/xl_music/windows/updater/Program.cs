// Standalone .NET Framework helper. No elevation, shell or network access.
using System;
using System.IO;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Threading;
using Microsoft.Win32;

static partial class Program {
    static readonly string Work = AppDomain.CurrentDomain.BaseDirectory;

    static void Check(bool value) {
        if (!value) throw new InvalidDataException();
    }

    static void Extract(string path, string digest, string dest) {
        Directory.CreateDirectory(dest);
        using (var input = File.OpenRead(path))
        using (var hash = SHA256.Create()) {
            Check(BitConverter.ToString(hash.ComputeHash(input)).Replace("-", "")
                .Equals(digest, StringComparison.OrdinalIgnoreCase));
            input.Position = 0;
            using (var zip = new ZipArchive(input, ZipArchiveMode.Read)) {
                long remaining = 1024L * 1024 * 1024;
                foreach (var entry in zip.Entries) {
                    string name = entry.FullName.Replace('/', '\\');
                    Check(!Path.IsPathRooted(name) && !name.Contains(":"));
                    string file = Path.GetFullPath(Path.Combine(dest, name));
                    Check(file.StartsWith(dest + "\\", StringComparison.OrdinalIgnoreCase));
                    Check(entry.Length >= 0 && entry.Length <= remaining);
                    remaining -= entry.Length;
                    if (name.EndsWith("\\")) { Directory.CreateDirectory(file); continue; }
                    Directory.CreateDirectory(Path.GetDirectoryName(file));
                    using (var source = entry.Open())
                    using (var output = new FileStream(file, FileMode.CreateNew)) {
                        byte[] buffer = new byte[65536];
                        int count;
                        while ((count = source.Read(buffer, 0, buffer.Length)) > 0) {
                            Check(output.Length + count <= entry.Length);
                            output.Write(buffer, 0, count);
                        }
                        Check(output.Length == entry.Length);
                    }
                }
            }
        }
        foreach (string f in new[]{"xl_music.exe","xl-updater.exe","xl_core.dll","data/app.so","xl-files.txt"})
            Check(File.Exists(Path.Combine(dest, f)));
    }

    // Never move a shared directory (Downloads, Desktop, or a music folder).
    static void Inspect(string root, string dir, HashSet<string> allowed) {
        Check((File.GetAttributes(dir) & FileAttributes.ReparsePoint) == 0);
        foreach (string file in Directory.GetFiles(dir)) {
            Check((File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0);
            Check(allowed.Contains(file.Substring(root.Length + 1)));
        }
        foreach (string sub in Directory.GetDirectories(dir)) Inspect(root, sub, allowed);
    }

    static void Validate(string root) {
        var files = new HashSet<string>(File.ReadAllLines(Path.Combine(root,"xl-files.txt")),
                                       StringComparer.OrdinalIgnoreCase);
        files.Add("xl-files.txt");
        Inspect(root, root, files);
    }

    static void Launch(string root) {
        var info = new ProcessStartInfo(Path.Combine(root,"xl_music.exe"));
        info.WorkingDirectory = root;
        info.UseShellExecute = false;
        using (var child = Process.Start(info)) Check(!child.WaitForExit(3000));
    }

    static void Swap(string root, string next, string backup, Action<string> launch) {
        Directory.Move(root, backup);
        try {
            Directory.Move(next, root);
            launch(root);
        } catch {
            if (Directory.Exists(root)) Directory.Move(root, next);
            Directory.Move(backup, root);
            throw;
        }
    }

    // The same ZIP also updates portable copies. Only touch the matching
    // per-user Inno Setup entry, and only after a successful restart.
    static void RefreshInstalledVersion(string root) {
        try {
            using (var key = Registry.CurrentUser.OpenSubKey(
                @"Software\Microsoft\Windows\CurrentVersion\Uninstall\XLMusic_is1", true)) {
                if (key == null) return;
                var location = key.GetValue("InstallLocation") as string;
                if (String.IsNullOrEmpty(location) || !Path.Combine(location, "player")
                    .Equals(root, StringComparison.OrdinalIgnoreCase)) return;
                string version = FileVersionInfo.GetVersionInfo(Path.Combine(root, "xl_music.exe")).ProductVersion;
                if (!String.IsNullOrEmpty(version)) key.SetValue("DisplayVersion", version.Split('+')[0]);
            }
        } catch (Exception) {
            // Registry access is optional. Never roll back a running player.
        }
    }

    static int Main(string[] args) {
#if TEST
        if (args.Length == 0) return RunTests();
#endif
        if (args.Length != 2) return 1;
        string root = null;
        bool exited = false;
        try {
            using (var player = Process.GetProcessById(int.Parse(args[0]))) {
                string exe = player.MainModule.FileName;
                Check(Path.GetFileName(exe).Equals("xl_music.exe", StringComparison.OrdinalIgnoreCase));
                root = Path.GetDirectoryName(exe);
                Check(Directory.GetParent(root).FullName.Equals(
                    new DirectoryInfo(Work).Parent.FullName, StringComparison.OrdinalIgnoreCase));
                string next = Path.Combine(Work,"new");
                Validate(root);
                Extract(Path.Combine(Work,"package.zip"), args[1], next);
                Validate(next);
                File.Delete(Path.Combine(Work,"package.zip"));
                File.WriteAllText(Path.Combine(Work,"ready"),"");
                if (!player.WaitForExit(30000)) return 2;
                exited = true;
                Validate(root);
                Swap(root, next, Path.Combine(Work,"previous"), Launch);
                RefreshInstalledVersion(root);
                return 0;
            }
        } catch {
            File.WriteAllText(Path.Combine(Work,"failed"),"");
            if (exited && Directory.Exists(root)) {
                try { Launch(root); } catch { }
            }
            return 1;
        }
    }
}
