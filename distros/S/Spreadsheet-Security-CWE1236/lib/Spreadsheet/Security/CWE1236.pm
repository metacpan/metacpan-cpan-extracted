package Spreadsheet::Security::CWE1236;

use 5.014;
use strict;
use warnings;
use Carp qw(croak);
use IO::Uncompress::Unzip qw($UnzipError);

our $VERSION = '1.00';

sub new {
    my ($class, %opts) = @_;
    return bless {
        delimiter         => $opts{delimiter} // ',',
        allow_signed_nums => $opts{allow_signed_nums} // 1,
    }, $class;
}

sub classify_cell {
    my ($self, $cell) = @_;
    return { safe => 1, risk => 'NONE', vector => undef } unless defined $cell && length $cell;

    # Detect leading control-character bypasses (Tab 0x09, CR 0x0D, LF 0x0A, Null 0x00)
    my $has_ctrl_prefix = ($cell =~ /^[\x00\x09\x0D\x0A\s]+([=+\-@|])/) ? 1 : 0;
    my $trimmed = $cell;
    $trimmed =~ s/^[\x00\x09\x0D\x0A\s]+//;

    return { safe => 1, risk => 'NONE', vector => undef } unless length $trimmed;

    my $first = substr($trimmed, 0, 1);
    if ($first ne '=' && $first ne '+' && $first ne '-' && $first ne '@' && $first ne '|') {
        return { safe => 1, risk => 'NONE', vector => undef };
    }

    # Distinguish benign signed numeric literals (-42.50, +1.25e4, -0.05%) when not control-prefixed
    if (!$has_ctrl_prefix && $self->{allow_signed_nums} && ($first eq '-' || $first eq '+')) {
        if ($trimmed =~ /^[+\-](?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+\-]?\d+)?%?$/) {
            return { safe => 1, risk => 'NONE', vector => undef };
        }
    }

    # Classify severity & attack vector per MITRE CWE-1236 / OWASP CSV Injection taxonomy
    if ($trimmed =~ /(?:cmd|powershell|bash|sh|wscript|cscript|mshta|rundll32)\s*\|/i || $trimmed =~ /!\s*['"]?[A-Z0-9]+/i && $trimmed =~ /\|/) {
        return {
            safe   => 0,
            risk   => 'CRITICAL',
            cwe    => 'CWE-1236',
            vector => 'DDE_COMMAND_EXECUTION',
        };
    }
    if ($trimmed =~ /\b(?:WEBSERVICE|IMPORTXML|IMPORTDATA|IMPORTHTML|IMPORTRANGE|FILTERXML|HYPERLINK|CALL|REGISTER\.ID)\s*\(/i) {
        return {
            safe   => 0,
            risk   => 'HIGH',
            cwe    => 'CWE-1236',
            vector => 'EXTERNAL_EXFILTRATION_FORMULA',
        };
    }
    if ($has_ctrl_prefix) {
        return {
            safe   => 0,
            risk   => 'HIGH',
            cwe    => 'CWE-1236',
            vector => 'CONTROL_PREFIX_BYPASS_FORMULA',
        };
    }

    return {
        safe   => 0,
        risk   => 'MEDIUM',
        cwe    => 'CWE-1236',
        vector => 'ACTIVE_SPREADSHEET_FORMULA',
    };
}

sub audit_csv_string {
    my ($self, $csv_text) = @_;
    croak "CSV string required" unless defined $csv_text;
    my $rows = _parse_rfc4180($csv_text, $self->{delimiter});

    my @findings;
    my $total_cells = 0;

    for my $r_idx (0 .. $#$rows) {
        my $row = $rows->[$r_idx];
        for my $c_idx (0 .. $#$row) {
            $total_cells++;
            my $val = $row->[$c_idx];
            my $res = $self->classify_cell($val);
            if (!$res->{safe}) {
                push @findings, {
                    row      => $r_idx + 1,
                    col      => $c_idx + 1,
                    a1_ref   => _col_to_letters($c_idx + 1) . ($r_idx + 1),
                    risk     => $res->{risk},
                    cwe      => $res->{cwe},
                    vector   => $res->{vector},
                    preview  => substr($val, 0, 80),
                };
            }
        }
    }

    return {
        row_count     => scalar(@$rows),
        cell_count    => $total_cells,
        finding_count => scalar(@findings),
        clean         => scalar(@findings) == 0 ? 1 : 0,
        findings      => \@findings,
    };
}

sub sanitize_csv_string {
    my ($self, $csv_text) = @_;
    croak "CSV string required" unless defined $csv_text;
    my $sep  = $self->{delimiter};
    my $rows = _parse_rfc4180($csv_text, $sep);

    my @out_lines;
    for my $row (@$rows) {
        my @encoded;
        for my $cell (@$row) {
            my $res = $self->classify_cell($cell);
            my $clean = $res->{safe} ? $cell : ("'" . $cell);
            push @encoded, _encode_rfc4180_field($clean, $sep);
        }
        push @out_lines, join($sep, @encoded);
    }
    return join("\r\n", @out_lines) . (@out_lines ? "\r\n" : "");
}

sub audit_ooxml_file {
    my ($self, $xlsx_path) = @_;
    croak "Path to OOXML (.xlsx/.xlsm) file required" unless defined $xlsx_path && -f $xlsx_path;

    my $z = IO::Uncompress::Unzip->new($xlsx_path)
        or croak "Cannot open OOXML ZIP '$xlsx_path': $UnzipError";

    my $has_vba_macros     = 0;
    my $has_xl4_macros     = 0;
    my @hidden_sheets;
    my @external_targets;
    my @dangerous_formulas;
    my $entry_count        = 0;

    my $status = 1;
    while ($status > 0) {
        my $header = $z->getHeaderInfo();
        my $name   = $header ? ($header->{Name} // '') : '';
        $entry_count++;

        if ($name =~ m{^xl/vbaProject\.bin$}i) {
            $has_vba_macros = 1;
        }
        elsif ($name =~ m{^xl/macrosheets/}i) {
            $has_xl4_macros = 1;
        }
        elsif ($name =~ m{^xl/workbook\.xml$}i) {
            my $xml = _read_zip_member($z);
            while ($xml =~ /<sheet\b([^>]+)>/gi) {
                my $attrs = $1;
                if ($attrs =~ /\bstate=["'](hidden|veryHidden)["']/i) {
                    my $st = $1;
                    my ($sname) = $attrs =~ /\bname=["']([^"']+)["']/i;
                    push @hidden_sheets, { name => ($sname // 'unnamed'), state => $st };
                }
            }
        }
        elsif ($name =~ m{^xl/(?:externalLinks/_rels/|worksheets/_rels/).*\.rels$}i) {
            my $xml = _read_zip_member($z);
            while ($xml =~ /<Relationship\b([^>]+)>/gi) {
                my $attrs = $1;
                if ($attrs =~ /\bTargetMode=["']External["']/i) {
                    my ($target) = $attrs =~ /\bTarget=["']([^"']+)["']/i;
                    push @external_targets, { part => $name, target => ($target // '') };
                }
            }
        }
        elsif ($name =~ m{^xl/externalLinks/externalLink\d+\.xml$}i) {
            my $xml = _read_zip_member($z);
            if ($xml =~ /<ddeLink\b([^>]*)/i) {
                my $attrs = $1;
                my ($svc) = $attrs =~ /\bddeService=["']([^"']+)["']/i;
                my ($top) = $attrs =~ /\bddeTopic=["']([^"']+)["']/i;
                push @external_targets, {
                    part   => $name,
                    target => "DDE:" . ($svc // 'unknown') . "|" . ($top // ''),
                };
            }
        }
        elsif ($name =~ m{^xl/worksheets/sheet\d+\.xml$}i) {
            my $xml = _read_zip_member($z);
            while ($xml =~ /<c\b([^>]*)>.*?<f(?:\s[^>]*)?>([^<]+)<\/f>/gis) {
                my ($c_attrs, $formula) = ($1, $2);
                if ($formula =~ /\b(?:WEBSERVICE|HYPERLINK|FILTERXML|CALL|REGISTER\.ID)\s*\(/i) {
                    my ($ref) = $c_attrs =~ /\br=["']([A-Z0-9]+)["']/i;
                    push @dangerous_formulas, {
                        sheet   => $name,
                        cell    => ($ref // '?'),
                        formula => substr($formula, 0, 100),
                    };
                }
            }
        }

        $status = $z->nextStream();
    }
    $z->close();

    my $risk = 'LOW';
    if ($has_vba_macros || $has_xl4_macros || @external_targets || @dangerous_formulas) {
        $risk = 'HIGH';
    }
    elsif (@hidden_sheets) {
        $risk = 'MEDIUM';
    }

    return {
        archive_entries    => $entry_count,
        overall_risk       => $risk,
        has_vba_macros     => $has_vba_macros,
        has_xl4_macros     => $has_xl4_macros,
        hidden_sheets      => \@hidden_sheets,
        external_targets   => \@external_targets,
        dangerous_formulas => \@dangerous_formulas,
    };
}

sub _read_zip_member {
    my ($z) = @_;
    my $buf = '';
    while (my $n = $z->read(my $chunk, 16384)) {
        last if $n < 0;
        $buf .= $chunk;
        last if length($buf) > 4_194_304;
    }
    return $buf;
}

sub _col_to_letters {
    my ($n) = @_;
    my $s = '';
    while ($n > 0) {
        my $rem = ($n - 1) % 26;
        $s = chr(65 + $rem) . $s;
        $n = int(($n - 1) / 26);
    }
    return $s;
}

sub _encode_rfc4180_field {
    my ($val, $sep) = @_;
    $val = '' unless defined $val;
    if (index($val, $sep) >= 0 || index($val, '"') >= 0 || $val =~ /[\r\n]/) {
        $val =~ s/"/""/g;
        return qq{"$val"};
    }
    return $val;
}

sub _parse_rfc4180 {
    my ($text, $sep) = @_;
    my @rows;
    my @cur_row;
    my $cur_field = '';
    my $in_quotes = 0;
    my $len       = length($text);
    my $i         = 0;

    return \@rows if $len == 0;

    while ($i < $len) {
        my $ch = substr($text, $i, 1);
        if ($in_quotes) {
            if ($ch eq '"') {
                if ($i + 1 < $len && substr($text, $i + 1, 1) eq '"') {
                    $cur_field .= '"';
                    $i += 2;
                    next;
                }
                $in_quotes = 0;
                $i++;
                next;
            }
            $cur_field .= $ch;
            $i++;
        }
        else {
            if ($ch eq '"' && length($cur_field) == 0) {
                $in_quotes = 1;
                $i++;
            }
            elsif ($ch eq $sep) {
                push @cur_row, $cur_field;
                $cur_field = '';
                $i++;
            }
            elsif ($ch eq "\r") {
                if ($i + 1 < $len && substr($text, $i + 1, 1) eq "\n") {
                    $i++;
                }
                push @cur_row, $cur_field;
                push @rows, [@cur_row];
                @cur_row   = ();
                $cur_field = '';
                $i++;
            }
            elsif ($ch eq "\n") {
                push @cur_row, $cur_field;
                push @rows, [@cur_row];
                @cur_row   = ();
                $cur_field = '';
                $i++;
            }
            else {
                $cur_field .= $ch;
                $i++;
            }
        }
    }
    if (length($cur_field) > 0 || @cur_row) {
        push @cur_row, $cur_field;
        push @rows, [@cur_row];
    }
    return \@rows;
}

1;

__END__

=encoding utf8

=head1 NAME

Spreadsheet::Security::CWE1236 - Pure-Perl MITRE CWE-1236 CSV formula-injection sanitizer and ECMA-376 (.xlsx/.xlsm) macro, DDE, and external-link exfiltration auditor

=head1 SYNOPSIS

    use Spreadsheet::Security::CWE1236;

    my $guard  = Spreadsheet::Security::CWE1236->new();
    my $report = $guard->audit_csv_string($untrusted_csv);

    if (!$report->{clean}) {
        for my $f (@{ $report->{findings} }) {
            printf "[%s] Cell %s: %s (%s)\n",
                $f->{risk}, $f->{a1_ref}, $f->{vector}, $f->{preview};
        }
        my $safe_csv = $guard->sanitize_csv_string($untrusted_csv);
    }

    # Inspect binary .xlsx / .xlsm archives for VBA, XL4 macros, veryHidden sheets & DDE
    my $xlsx_audit = $guard->audit_ooxml_file('submission.xlsx');

=head1 DESCRIPTION

C<Spreadsheet::Security::CWE1236> defends data-export pipelines, public portals,
and document ingestion gateways against spreadsheet formula injection
(B<MITRE CWE-1236>) and Office Open XML (B<ECMA-376>) exfiltration vectors using
only core Perl 5.14+ modules.

=over 4

=item * B<Context-Aware CWE-1236 Detection>

Flags executable triggers (C<=>, C<+>, C<->, C<@>, C<|>, leading C<0x09>/C<0x0D>
control-character bypasses, Dynamic Data Exchange C<cmd|'/c ...'!A0> payloads, and
C<WEBSERVICE>/C<IMPORTXML> SSRF functions) while preserving legitimate negative
and scientific-notation numeric values (e.g., C<-42.50>, C<+1.5e3>).

=item * B<RFC 4180 State-Machine CSV Sanitization>

Safely neutralizes dangerous cells inside quoted multiline fields without breaking
column alignment.

=item * B<Zero-Dependency Binary OOXML (.xlsx / .xlsm) Forensics>

Streams ZIP entries via core L<IO::Uncompress::Unzip> to uncover C<xl/vbaProject.bin>,
Excel 4.0 C<xl/macrosheets/>, C<veryHidden> worksheets, C<TargetMode="External">
beacons, and C<ddeLink> objects.

=back

=head1 SEE ALSO

=over 4

=item * MITRE CWE-1236: L<https://cwe.mitre.org/data/definitions/1236.html>

=item * Browser-based spreadsheet inspection & conversion utilities: L<https://utilvo.com/excel-tools>

=back

=head1 AUTHOR

Islam Ayoub (UTILVO) E<lt>info@utilvo.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright (c) 2026 Islam Ayoub / Utilvo.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
