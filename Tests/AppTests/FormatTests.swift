import Foundation

enum FormatTests {
    static func run(_ t: TestRunner) {
        t("fmt5dec pads tenths to 5 characters") {
            try expectEqual(Format.fmt5dec(0), "  0.0")
            try expectEqual(Format.fmt5dec(15), "  1.5")
            try expectEqual(Format.fmt5dec(9999), "999.9")
        }
        t("size base 2 matches ncdu's vectors") {
            let cases: [(UInt64, String)] = [
                (0, "  0.0   B"), (999, "999.0   B"), (1000, "  1.0 KiB"), (1024, "  1.0 KiB"),
                (102_400, "100.0 KiB"), (1_023_898, "999.9 KiB"), (1_023_949, "  1.0 MiB"),
                (1_048_523_571, "999.9 MiB"), (1_048_523_572, "  1.0 GiB"),
                (1_073_688_136_908, "999.9 GiB"), (1_073_688_136_909, "  1.0 TiB"),
                (1_099_456_652_194_611, "999.9 TiB"), (1_099_456_652_194_612, "  1.0 PiB"),
                (1_125_843_611_847_281_868, "999.9 PiB"), (1_125_843_611_847_281_869, "  1.0 EiB"),
                (.max, " 16.0 EiB"),
            ]
            for (v, s) in cases { try expectEqual(Format.sizeString(v, si: false), s, "\(v)") }
        }
        t("size base 10 matches ncdu's vectors") {
            let cases: [(UInt64, String)] = [
                (0, "  0.0  B"), (999, "999.0  B"), (1000, "  1.0 kB"), (1049, "  1.0 kB"),
                (1050, "  1.1 kB"), (999_899, "999.9 kB"), (999_949, "999.9 kB"), (999_950, "  1.0 MB"),
                (1_000_000, "  1.0 MB"), (999_850_009, "999.9 MB"), (999_949_999, "999.9 MB"),
                (999_950_000, "  1.0 GB"), (999_999_999, "  1.0 GB"), (.max, " 18.4 EB"),
            ]
            for (v, s) in cases { try expectEqual(Format.sizeString(v, si: true), s, "\(v)") }
        }
        t("number groups thousands") {
            try expectEqual(Format.number(0, separator: ","), "0")
            try expectEqual(Format.number(999, separator: ","), "999")
            try expectEqual(Format.number(1000, separator: ","), "1,000")
            try expectEqual(Format.number(1_234_567, separator: "."), "1.234.567")
            try expect(!Format.groupingSeparator.isEmpty)
        }
        t("percent rounds tenths and caps at 100") {
            try expectEqual(Format.percent(1, of: 3), " 33.3%")
            try expectEqual(Format.percent(2, of: 3), " 66.7%")
            try expectEqual(Format.percent(5, of: 0), "100.0%")
            try expectEqual(Format.percent(0, of: 0), "  0.0%")
            try expectEqual(Format.percent(UInt64(1) << 60, of: UInt64(1) << 61), " 50.0%")
        }
        t("itemCount column formats") {
            try expectEqual(Format.itemCount(7, separator: ","), "     7")
            try expectEqual(Format.itemCount(999, separator: ","), "   999")
            try expectEqual(Format.itemCount(1234, separator: ","), " 1,234")
            try expectEqual(Format.itemCount(12345, separator: ","), "12,345")
            try expectEqual(Format.itemCount(123_456, separator: ","), "123.5k")
            try expectEqual(Format.itemCount(999_949, separator: ","), "999.9k")
            try expectEqual(Format.itemCount(999_950, separator: ","), "  1.0M")
            try expectEqual(Format.itemCount(999_950_000, separator: ","), "  > 1G")
        }
        t("mtime formats in local time or reports none") {
            setenv("TZ", "UTC", 1)
            tzset()
            try expectEqual(Format.mtime(0), "1970-01-01 00:00:00 +0000")
            try expectEqual(Format.mtime(1_700_000_000), "2023-11-14 22:13:20 +0000")
            try expectEqual(Format.mtime(nil), Format.noMTime)
            try expectEqual(Format.noMTime.count, 25)
        }
        t("mode strings like ls -l") {
            try expectEqual(Format.mode(0o040755), "drwxr-xr-x")
            try expectEqual(Format.mode(0o100644), "-rw-r--r--")
            try expectEqual(Format.mode(0o120777), "lrwxrwxrwx")
            try expectEqual(Format.mode(0o104755), "-rwsr-xr-x")
            try expectEqual(Format.mode(0o102644), "-rw-r-Sr--".replacingOccurrences(of: "S", with: "s"))
            try expectEqual(Format.mode(0o041777), "drwxrwxrwt")
            try expectEqual(Format.mode(0o101644), "-rw-r--r-T")
            try expectEqual(Format.mode(0o010600), "prw-------")
            try expectEqual(Format.mode(0o140600), "srw-------")
            try expectEqual(Format.mode(0o020600), "crw-------")
            try expectEqual(Format.mode(0o060600), "brw-------")
            try expectEqual(Format.mode(0o000600), "?rw-------")
        }
        t("width counts wide characters as 2") {
            try expectEqual(Format.width("abc"), 3)
            try expectEqual(Format.width("ＡＢ"), 4)
            try expectEqual(Format.width("日本"), 4)
            try expectEqual(Format.width("e\u{301}"), 1)
        }
        t("display escapes control characters") {
            try expectEqual(Format.display("plain"), "plain")
            try expectEqual(Format.display("a\nb\u{7F}"), "a\\x0Ab\\x7F")
        }
        t("shorten matches ncdu's vectors") {
            let cases: [(String, Int, String)] = [
                ("abcde", 3, "..."), ("abcde", 5, "abcde"), ("abcde", 4, "...e"),
                ("abcdefgh", 6, "a...gh"), ("abcdefgh", 7, "ab...gh"),
                ("ＡＢＣＤＥＦＧＨ", 16, "ＡＢＣＤＥＦＧＨ"), ("ＡＢＣＤＥＦＧＨ", 7, "Ａ...Ｈ"),
                ("ＡＢＣＤＥＦＧＨ", 8, "Ａ...Ｈ"), ("ＡＢＣＤＥＦＧＨ", 9, "Ａ...ＧＨ"),
                ("ＡaＢＣＤＥＦＧＨ", 8, "Ａ...Ｈ"), ("ＡＢＣＤＥＦＧaＨ", 8, "Ａ...aＨ"),
                ("ＡＢＣＤＥＦＧＨ", 15, "ＡＢＣ...ＦＧＨ"),
            ]
            for (s, w, e) in cases { try expectEqual(Format.shorten(s, w), e, "\(s) @\(w)") }
        }
        t("natural order sorts ncdu's (sourcefrog) list") {
            let w = ["1-02", "1-2", "1-20", "1.002.01", "1.002.03", "1.002.08", "1.009.02", "1.009.10",
                     "1.009.20", "1.010.12", "1.011.02", "10-20", "1999-3-3", "1999-12-25", "2000-1-2",
                     "2000-1-10", "2000-3-23", "fred", "jane", "pic01", "pic02", "pic02a", "pic02000",
                     "pic05", "pic2", "pic3", "pic4", "pic 4 else", "pic 5", "pic 5 ", "pic 5 something",
                     "pic 6", "pic   7", "pic100", "pic100a", "pic120", "pic121", "tom", "x2-g8",
                     "x2-y08", "x2-y7", "x8-y8"]
            for i in w.indices {
                try expectEqual(NaturalOrder.compare(w[i], w[i]), .orderedSame, w[i])
                for j in w.indices where j != i {
                    try expectEqual(NaturalOrder.compare(w[i], w[j]), j < i ? .orderedDescending : .orderedAscending,
                                    "\(w[i]) vs \(w[j])")
                }
            }
        }
    }
}
