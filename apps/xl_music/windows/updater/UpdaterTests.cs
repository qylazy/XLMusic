using System;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;

// Compiled only in the Windows release verification job.
partial class Program {
    static int RunTests() {
        string temp = Path.Combine(Path.GetTempPath(), "XL test " + Guid.NewGuid());
        string root = Path.Combine(temp,"player");
        string next = Path.Combine(temp,"new");
        string backup = Path.Combine(temp,"backup");
        try {
            Directory.CreateDirectory(root);
            File.WriteAllText(Path.Combine(root,"xl-files.txt"),"");
            Validate(root);
            File.WriteAllText(Path.Combine(root,"private.mp3"),"user");
            bool blocked = false;
            try { Validate(root); } catch (InvalidDataException) { blocked = true; }
            Check(blocked);
            File.Delete(Path.Combine(root,"private.mp3"));
            string zip = Path.Combine(temp,"test.zip");
            using (var stream = File.Create(zip))
            using (var package = new ZipArchive(stream,ZipArchiveMode.Create))
                package.CreateEntry("../escape");
            string digest;
            using (var hash = SHA256.Create())
                digest = BitConverter.ToString(hash.ComputeHash(File.ReadAllBytes(zip))).Replace("-","");
            foreach (string candidate in new[]{"bad",digest}) {
                blocked = false;
                try { Extract(zip,candidate,next); } catch (InvalidDataException) { blocked = true; }
                Check(blocked && !File.Exists(Path.Combine(temp,"escape")));
            }
            File.WriteAllText(Path.Combine(next,"new.txt"),"");
            try { Swap(root,next,backup,delegate { throw new IOException(); }); }
            catch (IOException) { }
            Check(File.Exists(Path.Combine(root,"xl-files.txt")) && Directory.Exists(next));
            Swap(root,next,backup,delegate(string path) { Check(File.Exists(Path.Combine(path,"new.txt"))); });
            Check(File.Exists(Path.Combine(backup,"xl-files.txt")));
            return 0;
        } finally { Directory.Delete(temp,true); }
    }
}
