using EasyInput.Packaging;
if (args.Length != 2) { Console.Error.WriteLine("usage: audit PUBLISH_DIR MANIFEST_PATH"); return 2; }
try { PackageAudit.Verify(args[0], args[1]); return 0; } catch (Exception ex) { Console.Error.WriteLine(ex.Message); return 1; }