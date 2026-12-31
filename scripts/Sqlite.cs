// Only open a private offline copy. A read-only SQLite connection may still allocate
// WAL sidecars. The Windows system library avoids dependency/version guessing.
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace DriveMover {
    public sealed class Summary {
        public string Id, Title, Preview, LastModified, Steps;
    }

    public static class Sqlite {
        const string Lib="winsqlite3.dll";
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_open_v2(byte[] name,out IntPtr db,int flags,IntPtr vfs);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_close(IntPtr db);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_prepare_v2(IntPtr db,byte[] sql,int size,out IntPtr stmt,IntPtr tail);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_step(IntPtr stmt);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_finalize(IntPtr stmt);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern IntPtr sqlite3_column_text16(IntPtr stmt,int index);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern int sqlite3_column_bytes16(IntPtr stmt,int index);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport(Lib,CallingConvention=CallingConvention.Cdecl)]
        static extern IntPtr sqlite3_errmsg16(IntPtr db);

        static byte[] Utf8(string s) { return Encoding.UTF8.GetBytes(s+"\0"); }
        static string Text(IntPtr stmt,int index) {
            IntPtr p=sqlite3_column_text16(stmt,index);
            if(p==IntPtr.Zero) return "";
            int bytes=sqlite3_column_bytes16(stmt,index);
            if(bytes>8*1024*1024) throw new InvalidDataException("Oversized index field");
            return Marshal.PtrToStringUni(p,bytes/2);
        }
        static void Query(IntPtr db,string sql,Action<IntPtr> row) {
            IntPtr stmt;
            if(sqlite3_prepare_v2(db,Utf8(sql),-1,out stmt,IntPtr.Zero)!=0)
                throw new InvalidDataException("SQLite: "+Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
            try {
                int rc;
                while((rc=sqlite3_step(stmt))==100) row(stmt);
                if(rc!=101) throw new InvalidDataException("SQLite: "+Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
            } finally { sqlite3_finalize(stmt); }
        }
        public static bool Header(string path) {
            byte[] bytes=new byte[16];
            using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read))
                return f.Read(bytes,0,bytes.Length)==16 && Encoding.ASCII.GetString(bytes)=="SQLite format 3\0";
        }
        public static Summary[] CheckOffline(string path,bool index,bool preview) {
            if(!Header(path)) throw new InvalidDataException("Unrecognized SQLite header");
            var result=new List<Summary>();
            IntPtr db;
            int rc=sqlite3_open_v2(Utf8(path),out db,1,IntPtr.Zero); // SQLITE_OPEN_READONLY
            try {
                if(rc!=0) throw new InvalidDataException("Could not open SQLite snapshot, code "+rc);
                Query(db,"PRAGMA trusted_schema=OFF",delegate(IntPtr row){});
                int n=0;
                Query(db,"PRAGMA quick_check(1)",delegate(IntPtr row) {
                    if(Text(row,0)!="ok") throw new InvalidDataException("SQLite quick_check failed");
                    n++;
                });
                if(n!=1) throw new InvalidDataException("SQLite quick_check gave no definite result");
                if(index) {
                    int regular=0;
                    Query(db,"SELECT 1 FROM sqlite_master WHERE type='table' AND name='conversation_summaries' AND sql NOT LIKE 'CREATE VIRTUAL%'",delegate(IntPtr r){regular++;});
                    if(regular!=1) throw new InvalidDataException("Unsupported conversation index schema");
                    var columns=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    Query(db,"PRAGMA table_info(conversation_summaries)",delegate(IntPtr r){columns.Add(Text(r,1));});
                    foreach(string c in new string[]{"conversation_id","project_id","parent_conversation_id","title","last_modified_time","step_count"})
                        if(!columns.Contains(c)) throw new InvalidDataException("Unsupported index, missing column "+c);
                    if(preview && !columns.Contains("preview")) throw new InvalidDataException("No preview column in index");
                    Query(db,"SELECT conversation_id,title,"+(preview?"preview":"''")+
                        ",last_modified_time,step_count FROM conversation_summaries "+
                        "WHERE project_id='outside-of-project' AND (parent_conversation_id='' OR parent_conversation_id IS NULL) "+
                        "ORDER BY last_modified_time DESC, conversation_id",delegate(IntPtr row) {
                        result.Add(new Summary { Id=Text(row,0),Title=Text(row,1),Preview=Text(row,2),LastModified=Text(row,3),Steps=Text(row,4) });
                    });
                }
            } finally { if(db!=IntPtr.Zero) sqlite3_close(db); }
            return result.ToArray();
        }
    }
}
