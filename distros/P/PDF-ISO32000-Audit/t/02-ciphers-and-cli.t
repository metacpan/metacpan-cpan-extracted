use 5.014;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use PDF::ISO32000::Audit;
use PDF::ISO32000::Audit::CycloneDX;
use PDF::ISO32000::Audit::Incremental;

# Test cipher variants (RC4-40, RC4-128, AES-128-CBC, Unencrypted)
my $unenc = PDF::ISO32000::Audit::CycloneDX->detect_encryption("%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n");
is($unenc->{algorithm}, 'NONE', 'Unencrypted PDF reports NONE');

my $rc4_40 = PDF::ISO32000::Audit::CycloneDX->detect_encryption("%PDF-1.4\n<< /Encrypt << /Filter /Standard /V 1 /R 2 >> >>\n%%EOF\n");
is($rc4_40->{algorithm}, 'RC4-40', 'Detects legacy RC4-40');

my $aes_128 = PDF::ISO32000::Audit::CycloneDX->detect_encryption("%PDF-1.6\n<< /Encrypt << /Filter /Standard /V 4 /R 4 /CF << /StdCF << /CFM /AESV2 >> >> >> >>\n%%EOF\n");
is($aes_128->{algorithm}, 'AES-128-CBC', 'Detects ISO 32000-1 V=4 AES-128-CBC');

# Test UTF-16BE hex string decoding in /Info dictionary
my $utf16_pdf = "%PDF-1.7\n1 0 obj << /Title <FEFF005500740069006C0076006F> >> endobj\n%%EOF\n";
my $auditor = PDF::ISO32000::Audit->new();
my $rep = $auditor->inspect_bytes($utf16_pdf);
is($rep->{metadata}{title}, 'Utilvo', 'Decodes UTF-16BE BOM hex /Title accurately');

# Test inspect_file & CLI execution on temporary disk files
my $dir = tempdir(CLEANUP => 1);
my $pdf_file = File::Spec->catfile($dir, 'sample.pdf');
my $clean_file = File::Spec->catfile($dir, 'clean.pdf');

open my $fh, '>:raw', $pdf_file or die "Cannot write temp pdf: $!";
print {$fh} "%PDF-1.7\n1 0 obj << /Type /Catalog /Lang (en) /MarkInfo << /Marked true >> /StructTreeRoot 2 0 R /ViewerPreferences << /DisplayDocTitle true >> >> endobj\n3 0 obj << /Title (Spec) >> endobj\n%%EOF\n%update\n4 0 obj << /URI (https://utilvo.com) >> endobj\n%%EOF\n";
close $fh;

my $f_rep = $auditor->inspect_file($pdf_file);
is($f_rep->{incremental}{revision_count}, 2, 'inspect_file reads multi-revision file from disk');
is($f_rep->{pdfua}{is_pdfua_candidate}, 1, 'File passes core PDF/UA-1 candidate criteria');

my $cli = File::Spec->catfile('bin', 'pdf-iso32000-audit');
my $out = `"$^X" -Ilib "$cli" --version`;
like($out, qr/pdf-iso32000-audit v1\.00/, 'CLI --version runs cleanly');

my $strip_out = `"$^X" -Ilib "$cli" --strip-incremental "$clean_file" "$pdf_file"`;
like($strip_out, qr/Wrote sanitized baseline revision/, 'CLI --strip-incremental writes baseline file');
ok(-f $clean_file && -s $clean_file < -s $pdf_file, 'Sanitized output file is smaller than incremental input');

done_testing();
