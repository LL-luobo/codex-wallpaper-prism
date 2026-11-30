using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace CodexPrism
{
    public sealed class PrismPathListing
    {
        public bool IsFile { get; set; }
        public List<PrismPathEntry> Entries { get; private set; }
        public PrismPathListing() { Entries = new List<PrismPathEntry>(); }
    }

    public sealed class PrismPathEntry
    {
        public string Name { get; private set; }
        public string FullPath { get; private set; }
        public string Kind { get; private set; }
        public bool IsDirectory { get { return Kind == "folder" || Kind == "drive"; } }

        private PrismPathEntry(string name, string fullPath, string kind)
        {
            Name = name;
            FullPath = fullPath;
            Kind = kind;
        }

        public static string MediaKind(string path)
        {
            switch (Path.GetExtension(path).ToLowerInvariant())
            {
                case ".jpg": case ".jpeg": case ".png": case ".bmp": case ".tif": case ".tiff":
                    return "image";
                case ".mp4": case ".m4v": case ".wmv": case ".mov": case ".webm":
                    return "video";
                default:
                    return null;
            }
        }

        public static Task<PrismPathListing> ReadAsync(string directory, bool foldersOnly, bool confirmFolder, CancellationToken token)
        {
            return Task.Run(() => {
                var result = new PrismPathListing();
                var entries = result.Entries;
                if (String.IsNullOrEmpty(directory)) {
                    foreach (string drive in Environment.GetLogicalDrives())
                        entries.Add(new PrismPathEntry(drive, drive, "drive"));
                    return result;
                }
                if ((File.GetAttributes(directory) & FileAttributes.Directory) == 0) {
                    result.IsFile = true;
                    return result;
                }
                if (confirmFolder) return result;
                var root = new DirectoryInfo(directory);
                foreach (FileSystemInfo item in root.EnumerateFileSystemInfos()) {
                    token.ThrowIfCancellationRequested();
                    if ((item.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0) continue;
                    bool isFolder = (item.Attributes & FileAttributes.Directory) != 0;
                    string kind = isFolder ? "folder" : foldersOnly ? null : MediaKind(item.Name);
                    if (kind != null) entries.Add(new PrismPathEntry(item.Name, item.FullName, kind));
                }
                entries.Sort((left, right) => {
                    int order = right.IsDirectory.CompareTo(left.IsDirectory);
                    return order != 0 ? order : StringComparer.CurrentCultureIgnoreCase.Compare(left.Name, right.Name);
                });
                return result;
            }, token);
        }
    }
}
