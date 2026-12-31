// Windows 10+ primitives for the PowerShell 5.1/7 hosts. No command interpreter,
// no elevation and no recursive delete. All public entry points receive literal paths.
using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;

namespace DriveMover {
    public sealed class Item {
        public string Relative, Hash, Id;
        public bool IsDir;
        public long Bytes, WriteTime;
    }

    public sealed class Inventory {
        public string Digest;
        public long Bytes, Files, Folders, Allocated;
        public readonly SortedDictionary<string,Item> Entries =
            new SortedDictionary<string,Item>(StringComparer.Ordinal);
    }

    public static class Disk {
        const int Normal=0x80, Dir=0x10, Reparse=0x400, Offline=0x1000, Encrypted=0x4000;
        const int BackupSemantics=0x02000000, NoFollow=0x00200000;
        const uint Read=0x80000000, DeleteAccess=0x10000;
        const int Missing=-1;
        [StructLayout(LayoutKind.Sequential)]
        struct Info {
            public int Attributes;
            public uint CreatedLo,CreatedHi,AccessLo,AccessHi,WriteLo,WriteHi;
            public uint Serial,SizeHi,SizeLo,Links,IndexHi,IndexLo;
        }
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        struct StreamInfo {
            public long Size;
            [MarshalAs(UnmanagedType.ByValTStr,SizeConst=296)] public string Name;
        }
        [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
        struct Search {
            public int Attributes;
            public uint C0,C1,A0,A1,W0,W1,SizeHi,SizeLo,Reserved0,Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr,SizeConst=14)] public string Alternate;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Security {
            public int Size;
            public IntPtr Descriptor;
            public int Inherit;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr sa,int creation,int flags,IntPtr template);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder path,int len,int flags);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern int GetFileAttributesW(string path);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool GetDiskFreeSpaceW(string root,out uint cluster,out uint sector,out uint free,out uint total);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool GetDiskFreeSpaceExW(string path,out long available,out long total,out long free);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern IntPtr FindFirstFileW(string path,out Search result);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool FindNextFileW(IntPtr h,out Search result);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern IntPtr FindFirstStreamW(string path,int level,out StreamInfo stream,int flags);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool FindNextStreamW(IntPtr h,out StreamInfo stream);
        [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr h);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool CopyFileW(string a,string b,bool failIfExists);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool MoveFileExW(string a,string b,int flags);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool CreateDirectoryW(string path,IntPtr sa);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,EntryPoint="CreateDirectoryW")]
        static extern bool CreatePrivate(string path,ref Security sa);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool RemoveDirectoryW(string path);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool DeviceIoControl(SafeFileHandle h,uint code,byte[] input,int size,
            IntPtr output,int length,out int returned,IntPtr overlapped);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle h,int infoClass,ref int info,int len);
        [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text,int revision,out IntPtr sd,IntPtr size);
        [DllImport("advapi32.dll",CharSet=CharSet.Unicode)]
        static extern uint GetNamedSecurityInfoW(string name,int type,uint info,IntPtr owner,IntPtr group,out IntPtr acl,IntPtr sacl,out IntPtr sd);
        [DllImport("advapi32.dll",SetLastError=true)]
        static extern bool GetAce(IntPtr acl,int index,out IntPtr ace);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

        static Exception Error(string path,int code) {
            return new IOException(new Win32Exception(code).Message+" ["+code+"] "+path);
        }
        static Exception Last(string path) { return Error(path,Marshal.GetLastWin32Error()); }
        static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-","").ToLowerInvariant(); }
        public static string HashText(string text) {
            using(var h=SHA256.Create()) return Hex(h.ComputeHash(Encoding.UTF8.GetBytes(text)));
        }
        static string X(string p) { return @"\\?\"+p; }
        public static string Full(string path) {
            if(String.IsNullOrWhiteSpace(path) || path.Length<3 || path[1]!=':' || path[2]!='\\' ||
               !((path[0]>='A'&&path[0]<='Z')||(path[0]>='a'&&path[0]<='z')) ||
               path.IndexOf(':',2)>=0 || path.Contains("/") || path.IndexOfAny(new char[]{'*','?','"','|','<','>'})>=0)
                throw new IOException("Invalid local path: "+path);
            string p=path.Length>3 ? path.TrimEnd('\\') : path;
            if(p.Length<3 || p.Length>32000) throw new IOException("Unsupported path: "+path);
            if(p.Length>3) foreach(string s in p.Substring(3).Split('\\')) {
                if(s.Length==0 || s.Length>255 || s.EndsWith(".",StringComparison.Ordinal) || s.EndsWith(" ",StringComparison.Ordinal) ||
                   System.Text.RegularExpressions.Regex.IsMatch(s,@"(?i)^(con|prn|aux|nul|com[1-9\u00b9\u00b2\u00b3]|lpt[1-9\u00b9\u00b2\u00b3])\s*(\.|$)|[\x00-\x1f]"))
                    throw new IOException("Unsupported component: "+s);
            }
            return p;
        }
        static int Attr(string p) {
            int a=GetFileAttributesW(X(p));
            if(a!=Missing) return a;
            int e=Marshal.GetLastWin32Error();
            if(e==2 || e==3) return Missing;
            throw Error(p,e);
        }
        static void Plain(int attr,string p) {
            if(attr==Missing || (attr & (Reparse|Offline|Encrypted))!=0)
                throw new IOException("Missing, reparse, offline or encrypted: "+p);
        }
        static SafeFileHandle Open(string p,uint access,uint share,bool follow) {
            var h=CreateFileW(X(p),access,share,IntPtr.Zero,3,BackupSemantics|(follow?0:NoFollow),IntPtr.Zero);
            if(h.IsInvalid) { var ex=Last(p); h.Dispose(); throw ex; }
            return h;
        }
        static Info Inspect(SafeFileHandle h,string p) {
            Info info;
            if(!GetFileInformationByHandle(h,out info)) throw Last(p);
            return info;
        }
        static string Key(Info i) {
            return i.Serial.ToString("X8")+"-"+i.IndexHi.ToString("X8")+i.IndexLo.ToString("X8");
        }
        static string Final(SafeFileHandle h,string p) {
            var b=new StringBuilder(32768);
            uint n=GetFinalPathNameByHandleW(h,b,b.Capacity,0);
            if(n==0 || n>=b.Capacity) throw Last(p);
            string value=b.ToString();
            if(!value.StartsWith(@"\\?\",StringComparison.Ordinal)) throw new IOException("No physical path: "+p);
            return value.Substring(4);
        }
        // Walk components without following a link, including the user-selected parent.
        // For a missing leaf, return the nearest existing ordinary directory.
        public static string Anchor(string path) {
            string p=Full(path), current=p.Substring(0,3);
            if(p.Length>3) foreach(string component in p.Substring(3).Split('\\')) {
                string next=current.TrimEnd('\\')+"\\"+component;
                int attr=Attr(next);
                if(attr==Missing) break;
                Plain(attr,next);
                if((attr&Dir)==0) throw new IOException("A file blocks the destination: "+next);
                current=next;
            }
            using(var h=Open(current,0,7,false)) {
                string actual=Final(h,current);
                if(!String.Equals(actual.TrimEnd('\\'),current.TrimEnd('\\'),StringComparison.OrdinalIgnoreCase))
                    throw new IOException("Redirected or aliased path: "+current);
            }
            return current;
        }
        public static void RequireDir(string path) {
            if(!String.Equals(Anchor(path),Full(path),StringComparison.OrdinalIgnoreCase))
                throw new DirectoryNotFoundException(path);
        }
        static string Parent(string path) {
            int n=path.LastIndexOf('\\');
            return n<=2 ? path.Substring(0,3) : path.Substring(0,n);
        }
        public static string Kind(string path) {
            string p=Full(path);
            if(p.Length>3 && !String.Equals(Anchor(Parent(p)),Parent(p),StringComparison.OrdinalIgnoreCase)) return "Missing";
            int a=Attr(p);
            if(a==Missing) return "Missing";
            if((a&Reparse)!=0) return "Link";
            Plain(a,p);
            return (a&Dir)!=0 ? "Directory":"File";
        }
        public static string Id(string path) {
            RequireDir(path);
            using(var h=Open(path,0,7,false)) {
                Info i=Inspect(h,path);
                Plain(i.Attributes,path);
                return Key(i);
            }
        }
        public static string LinkId(string path) {
            if(Kind(path)!="Link") throw new IOException("Not a link: "+path);
            using(var h=Open(path,0,7,false)) return Key(Inspect(h,path));
        }
        [DllImport("kernel32.dll",SetLastError=true,EntryPoint="DeviceIoControl")]
        static extern bool ReadReparsePoint(SafeFileHandle h,uint code,IntPtr input,int size,
            [Out] byte[] data,int capacity,out int returned,IntPtr overlapped);
        // Inspect the reparse buffer itself before ever resolving a junction.
        public static string ReadJunction(string path) {
            if(Kind(path)!="Link") throw new IOException("Not a junction: "+path);
            using(var h=Open(path,0,7,false)) {
                byte[] buf=new byte[16384];
                int used;
                if(!ReadReparsePoint(h,0x000900A8,IntPtr.Zero,0,buf,buf.Length,out used,IntPtr.Zero))
                    throw Last(path);
                if(used<16 || BitConverter.ToUInt32(buf,0)!=0xA0000003)
                    throw new IOException("Not a directory junction: "+path);
                int start=16+BitConverter.ToUInt16(buf,8), count=BitConverter.ToUInt16(buf,10);
                if((count&1)!=0 || (start&1)!=0 || start+count>used)
                    throw new IOException("Unexpected junction data: "+path);
                string nt=Encoding.Unicode.GetString(buf,start,count);
                if(!nt.StartsWith(@"\??\",StringComparison.Ordinal)) throw new IOException("Non-local junction: "+path);
                return Full(nt.Substring(4));
            }
        }
        public static void RequireLink(string path,string target,string targetId) {
            if(Kind(path)!="Link" || Id(target)!=targetId) throw new IOException("Unexpected link or volume: "+path);
            if(!String.Equals(ReadJunction(path),target,StringComparison.OrdinalIgnoreCase))
                throw new IOException("Junction target mismatch: "+path);
            using(var h=Open(path,0,7,true)) {
                if(Key(Inspect(h,path))!=targetId || !String.Equals(Final(h,path),target,StringComparison.OrdinalIgnoreCase))
                    throw new IOException("Junction target mismatch: "+path);
            }
        }
        // Mount-point reparse data uses byte offsets from the start of PathBuffer.
        // Build the junction literally so brackets and percent signs are never
        // interpreted as a PowerShell wildcard or a command-line expansion.
        public static void CreateLink(string path,string target,string targetId) {
            string link=Full(path), dest=Full(target);
            RequireDir(Parent(link));
            if(Id(dest)!=targetId || Attr(link)!=Missing) throw new IOException("Invalid junction endpoints: "+link);
            byte[] subst=Encoding.Unicode.GetBytes(@"\??\"+dest);
            byte[] display=Encoding.Unicode.GetBytes(dest);
            int length=8+subst.Length+2+display.Length+2;
            if(length+8>16384) throw new IOException("Junction path too long: "+dest);
            byte[] buffer;
            using(var ms=new MemoryStream())
            using(var w=new BinaryWriter(ms)) {
                w.Write(0xA0000003u); // IO_REPARSE_TAG_MOUNT_POINT
                w.Write((ushort)length); w.Write((ushort)0);
                w.Write((ushort)0); w.Write((ushort)subst.Length);
                w.Write((ushort)(subst.Length+2)); w.Write((ushort)display.Length);
                w.Write(subst); w.Write((ushort)0);
                w.Write(display); w.Write((ushort)0);
                buffer=ms.ToArray();
            }
            if(!CreateDirectoryW(X(link),IntPtr.Zero)) throw Last(link);
            string id=Id(link);
            try {
                using(var h=Open(link,0x40000000,0,false)) {
                    Info i=Inspect(h,link);
                    Plain(i.Attributes,link);
                    if(Key(i)!=id) throw new IOException("Pending directory changed: "+link);
                    int result;
                    if(!DeviceIoControl(h,0x000900A4,buffer,buffer.Length,IntPtr.Zero,0,out result,IntPtr.Zero))
                        throw Last(link);
                }
            } catch {
                if(Kind(link)=="Directory" && Id(link)==id) RemoveDirectoryW(X(link));
                throw;
            }
            RequireLink(link,dest,targetId);
        }
        public static void Unlink(string path,string target,string targetId) {
            RequireLink(path,target,targetId);
            if(!RemoveDirectoryW(X(path))) throw Last(path);
        }
        public static long Free(string path) {
            string a=Anchor(path);
            long available,total,free;
            if(!GetDiskFreeSpaceExW(a,out available,out total,out free)) throw Last(a);
            return available;
        }
        public static long Cluster(string path) {
            uint cluster,sector,free,total;
            if(!GetDiskFreeSpaceW(Full(path).Substring(0,3),out cluster,out sector,out free,out total)) throw Last(path);
            return (long)cluster*sector;
        }
        public static void CheckDirectoryAccess(string path,bool rename) {
            RequireDir(path);
            // Request DELETE for a rename or FILE_ADD_SUBDIRECTORY for a parent.
            // Neither request changes contents or permissions.
            using(var h=Open(path,rename?DeleteAccess:4u,7,false)) {
                Plain(Inspect(h,path).Attributes,path);
            }
        }
        public static void Make(string path) {
            string p=Full(path),current=Anchor(p);
            if(current.Length<p.Length) foreach(string part in p.Substring(current.Length).TrimStart('\\').Split('\\')) {
                current=current.TrimEnd('\\')+"\\"+part;
                if(!CreateDirectoryW(X(current),IntPtr.Zero)) throw Last(current);
                Plain(Attr(current),current);
            }
            RequireDir(p);
        }
        public static void Private(string path,string sid) {
            string p=Full(path);
            RequireDir(Parent(p));
            IntPtr sd;
            string acl="D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;"+sid+")";
            if(!ConvertStringSecurityDescriptorToSecurityDescriptorW(acl,1,out sd,IntPtr.Zero)) throw Last(p);
            try {
                Security sa=new Security();
                sa.Size=Marshal.SizeOf(typeof(Security)); sa.Descriptor=sd;
                if(!CreatePrivate(X(p),ref sa)) throw Last(p);
            } finally { LocalFree(sd); }
            RequireDir(p);
        }
        public static void Move(string from,string to) {
            string src=Full(from),dst=Full(to);
            RequireDir(Parent(src)); RequireDir(Parent(dst));
            if(Attr(dst)!=Missing) throw new IOException("Destination already exists: "+dst);
            if(!MoveFileExW(X(src),X(dst),8)) throw Last(src+" -> "+dst);
        }
        // A deny ACE may encode restrictions that private inheritance cannot reproduce.
        static void CheckAcl(string p) {
            IntPtr acl,sd;
            uint status=GetNamedSecurityInfoW(X(p),1,4,IntPtr.Zero,IntPtr.Zero,out acl,IntPtr.Zero,out sd);
            if(status!=0) throw Error(p,(int)status);
            try {
                if(acl==IntPtr.Zero) throw new IOException("Unrestricted access descriptor: "+p);
                int count=Marshal.ReadInt16(acl,4);
                for(int i=0;i<count;i++) {
                    IntPtr ace;
                    if(!GetAce(acl,i,out ace)) throw Last(p);
                    int type=Marshal.ReadByte(ace);
                    if(type==1 || type==6 || type==10 || type==12)
                        throw new IOException("Deny ACL requires manual review: "+p);
                }
            } finally { LocalFree(sd); }
        }

        static IEnumerable<string> Names(string root) {
            Search result;
            IntPtr f=FindFirstFileW(X(root)+"\\*",out result);
            if(f==new IntPtr(-1)) {
                int code=Marshal.GetLastWin32Error();
                if(code==2) yield break;
                throw Error(root,code);
            }
            try {
                do {
                    if(result.Name!="." && result.Name!="..") yield return result.Name;
                } while(FindNextFileW(f,out result));
                int code=Marshal.GetLastWin32Error();
                if(code!=18) throw Error(root,code);
            } finally { FindClose(f); }
        }
        public static string[] Children(string root) {
            RequireDir(root);
            return new List<string>(Names(root)).ToArray();
        }
        static SortedDictionary<string,long> Streams(string p) {
            var result=new SortedDictionary<string,long>(StringComparer.Ordinal);
            StreamInfo item;
            IntPtr f=FindFirstStreamW(X(p),0,out item,0);
            if(f==new IntPtr(-1)) {
                int code=Marshal.GetLastWin32Error();
                if(code==38) return result;
                throw Error(p,code);
            }
            try {
                do {
                    if(item.Name!="::$DATA") {
                        if(!item.Name.EndsWith(":$DATA",StringComparison.OrdinalIgnoreCase))
                            throw new IOException("Unknown stream: "+p);
                        result.Add(item.Name,item.Size);
                    }
                } while(FindNextStreamW(f,out item));
                int code=Marshal.GetLastWin32Error();
                if(code!=38) throw Error(p,code);
            } finally { FindClose(f); }
            return result;
        }
        static string Content(SafeFileHandle h) {
            using(var stream=new FileStream(h,FileAccess.Read,131072,false))
            using(var hash=SHA256.Create()) return Hex(hash.ComputeHash(stream));
        }
        static string FileHash(string p) {
            using(var h=Open(p,Read,1,false)) {
                Info i=Inspect(h,p);
                Plain(i.Attributes,p);
                if(i.Links!=1 || (i.Attributes&Dir)!=0) throw new IOException("Hard link or directory: "+p);
                return Content(h);
            }
        }
        public static Item FileItem(string path,bool strong) {
            string p=Full(path);
            int a=Attr(p);
            Plain(a,p);
            if((a&Dir)!=0) throw new IOException("Not a file: "+p);
            Item r=new Item();
            if(strong) CheckAcl(p);
            using(var h=Open(p,strong ? Read : 0,strong ? 1u : 7u,false)) {
                Info i=Inspect(h,p);
                Plain(i.Attributes,p);
                if(strong && i.Links!=1) throw new IOException("Hard link requires review: "+p);
                r.Id=Key(i);
                r.Bytes=((long)i.SizeHi<<32)+i.SizeLo;
                r.WriteTime=((long)i.WriteHi<<32)+i.WriteLo;
                var streams=Streams(p);
                var b=new StringBuilder();
                foreach(var st in streams) {
                    r.Bytes+=st.Value;
                    if(strong) b.Append(st.Key.Length).Append(':').Append(st.Key).Append(':').Append(FileHash(p+st.Key));
                }
                if(strong) r.Hash=HashText(Content(h)+b.ToString());
            }
            return r;
        }
        public static void AssertRegular(string path) {
            RequireDir(Parent(Full(path)));
            if(Kind(path)!="File") throw new IOException("Expected an ordinary file: "+path);
            using(var h=Open(path,0,7,false)) {
                var i=Inspect(h,path);
                Plain(i.Attributes,path);
                if(i.Links!=1) throw new IOException("Hard linked file: "+path);
            }
        }
        public static Inventory Scan(string root,bool strong,long cluster) {
            RequireDir(root);
            if(cluster<=0) throw new ArgumentException("Invalid cluster size");
            var result=new Inventory();
            var pending=new Stack<string>();
            pending.Push("");
            var paths=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            while(pending.Count>0) {
                string rel=pending.Pop();
                string path=rel.Length==0?root:root+"\\"+rel;
                RequireDir(path);
                if(strong) {
                    CheckAcl(path);
                    if(Streams(path).Count>0) throw new IOException("Named directory stream: "+path);
                }
                foreach(string name in Names(path)) {
                    string full=Full(path+"\\"+name);
                    string relative=rel.Length==0 ? name : rel+"\\"+name;
                    if(!paths.Add(relative)) throw new IOException("Case collision: "+full);
                    int a=Attr(full);
                    Plain(a,full);
                    Item entry;
                    if((a&Dir)!=0) {
                        pending.Push(relative);
                        entry=new Item { IsDir=true,Hash="D" };
                        result.Folders++;
                        result.Allocated+=cluster;
                    } else {
                        entry=FileItem(full,strong);
                        result.Bytes+=entry.Bytes;
                        result.Files++;
                        result.Allocated+=Math.Max(cluster,((entry.Bytes+cluster-1)/cluster)*cluster);
                    }
                    entry.Relative=relative;
                    result.Entries.Add(relative,entry);
                }
            }
            if(strong) {
                using(var sha=SHA256.Create())
                using(var sink=new CryptoStream(Stream.Null,sha,CryptoStreamMode.Write))
                using(var writer=new BinaryWriter(sink,Encoding.UTF8)) {
                    foreach(var pair in result.Entries) {
                        writer.Write(pair.Key);
                        writer.Write(pair.Value.Hash);
                        writer.Write(pair.Value.Bytes);
                    }
                    writer.Flush();
                    sink.FlushFinalBlock();
                    result.Digest=Hex(sha.Hash);
                }
            }
            return result;
        }
        static bool Equal(Item a,Item b) { return a.IsDir==b.IsDir && a.Hash==b.Hash && a.Bytes==b.Bytes; }
        public static int Different(Inventory original,Inventory now) {
            int count=0;
            foreach(var row in original.Entries) {
                Item b;
                if(!now.Entries.TryGetValue(row.Key,out b) || !Equal(row.Value,b)) count++;
            }
            return count;
        }
        public static void WriteNew(string path,string text) {
            string p=Full(path);
            RequireDir(Parent(p));
            byte[] data=Encoding.UTF8.GetBytes(text);
            using(var h=CreateFileW(X(p),0x40000000,0,IntPtr.Zero,1,Normal,IntPtr.Zero)) {
                if(h.IsInvalid) throw Last(p);
                using(var f=new FileStream(h,FileAccess.Write)) {
                    f.Write(data,0,data.Length);
                    f.Flush(true);
                }
            }
            if(FileItem(p,true).Hash!=HashText(HashText(text)))
                throw new IOException("Cannot verify generated file: "+p);
        }
        public static void CopyOne(string src,string dst,Item expected) {
            RequireDir(Parent(Full(src)));
            RequireDir(Parent(Full(dst)));
            if(!Equal(FileItem(src,true),expected)) throw new IOException("Source changed: "+src);
            if(!CopyFileW(X(src),X(dst),true)) throw Last(dst);
            if(!Equal(FileItem(dst,true),expected)) throw new IOException("Copy verification failed: "+dst);
        }
        // Only a file that is absent from this transaction's staging tree is created.
        // A completed file is rehashed before reuse. Partial files stay outside the live tree.
        public static long CopyMissing(string source,string target,string temporary,Inventory baseline) {
            RequireDir(source); RequireDir(target); RequireDir(temporary);
            var existing=Scan(target,true,4096);
            if(Different(existing,baseline)!=0) throw new IOException("Unexpected file in private staging: "+target);
            long copied=0;
            foreach(var pair in baseline.Entries) {
                Item entry=pair.Value;
                if(existing.Entries.ContainsKey(pair.Key)) continue;
                string dst=target+"\\"+pair.Key;
                if(entry.IsDir) { Make(dst); continue; }
                string src=source+"\\"+pair.Key;
                string part=temporary+"\\"+Guid.NewGuid().ToString("N")+".partial";
                CopyOne(src,part,entry);
                Move(part,dst);
                copied++;
            }
            return copied;
        }
        // Used solely after a verified second copy exists. Refuse a late change,
        // a hard link, a reparse point, an extra file or a nonempty directory.
        public static void CanRetire(string root,Inventory current) {
            RequireDir(root);
            foreach(var row in current.Entries) {
                string p=root+"\\"+row.Key;
                using(var h=Open(p,DeleteAccess,7,false)) {
                    Info i=Inspect(h,p);
                    Plain(i.Attributes,p);
                    if(!row.Value.IsDir && (i.Links!=1 || Key(i)!=row.Value.Id || (i.Attributes&1)!=0))
                        throw new IOException("Read-only file or changed snapshot. Keep the source copy: "+p);
                }
            }
        }
        static void DropVerified(string path,Item record) {
            RequireDir(Parent(Full(path)));
            using(var h=Open(path,DeleteAccess|Read,1,false)) {
                Info i=Inspect(h,path);
                Plain(i.Attributes,path);
                if(i.Links!=1 || Key(i)!=record.Id || (i.Attributes&Dir)!=0)
                    throw new IOException("Identity changed: "+path);
                // A second read handle must share DELETE with the pinned handle.
                using(var read=Open(path,Read,5,false)) {
                    var streams=Streams(path);
                    var b=new StringBuilder();
                    foreach(var st in streams) {
                        using(var other=Open(path+st.Key,Read,5,false))
                            b.Append(st.Key.Length).Append(':').Append(st.Key).Append(':').Append(Content(other));
                    }
                    if(HashText(Content(read)+b.ToString())!=record.Hash) throw new IOException("Content changed: "+path);
                }
                int yes=1;
                if(!SetFileInformationByHandle(h,4,ref yes,4)) throw Last(path);
            }
        }
        public static void Retire(string root,string expectedId,Inventory verifiedCopy) {
            if(Id(root)!=expectedId) throw new IOException("Snapshot directory identity changed: "+root);
            var old=Scan(root,true,4096);
            if(Different(old,verifiedCopy)!=0) throw new IOException("Snapshot no longer matches: "+root);
            var folders=new Stack<string>();
            foreach(var row in old.Entries) {
                string path=root+"\\"+row.Key;
                if(row.Value.IsDir) folders.Push(path);
                else DropVerified(path,row.Value);
            }
            while(folders.Count>0) {
                string p=folders.Pop();
                RequireDir(p);
                if(!RemoveDirectoryW(X(p))) throw Last(p);
            }
            if(Id(root)!=expectedId || !RemoveDirectoryW(X(root))) throw new IOException("Cannot remove empty snapshot: "+root);
        }
    }
}
