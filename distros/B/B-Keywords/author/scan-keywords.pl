#!/usr/bin/env perl
# Scan a perl source checkout for keywords, special variables and
# core-called method names, and compare them against lib/B/Keywords.pm.
use strict;
use warnings;
use Getopt::Long qw(GetOptions);
use Pod::Usage qw(pod2usage);
use File::Spec::Functions qw(catfile);
use Cwd qw(abs_path);
use FindBin ();

my %opt = (
    keywords => abs_path(catfile($FindBin::Bin, '..', 'lib', 'B', 'Keywords.pm')),
);
GetOptions(\%opt, 'keywords|k=s', 'perl-version|V=s', 'cperl!', 'quiet|q', 'help|h')
    or pod2usage(2);
pod2usage(-verbose => 1, -exitval => 0) if $opt{help};
pod2usage(2) unless @ARGV == 1;
my $src = $ARGV[0];
die "$src is not a directory\n" unless -d $src;

my $version = $opt{'perl-version'} // checkout_version($src)
    // die "Can't determine perl version of $src, use --perl-version\n";
$version = numify($version);
my $cperl = $opt{cperl} // is_cperl($src);

my %KW = load_keywords($opt{keywords}, $version, $cperl);
my %in = map { $_ => { map { $_ => 1 } @{ $KW{$_} } } } keys %KW;

printf "Scanning %s (%sperl %s) against %s %s\n",
    $src, $cperl ? 'c' : '', pretty_version($version), $opt{keywords}, $KW{VERSION}[0];

my $failed = 0;

# --- keywords: the tokenizer's static keyword list
{
    my @kw;
    my $from;
    for my $f (qw(regen/keywords.pl keywords.pl)) {
        my $file = catfile($src, $f);
        next unless -f $file;
        my $data = 0;
        for (slurp_lines($file)) {
            if (!$data && /^__END__/) { $data = 1; next }
            push @kw, $1 if $data && !/^#/ && /^[-+ ]?(\w+)/;
        }
        $from = $f;
        last;
    }
    if (!@kw and -f catfile($src, 'keywords.h')) {
        @kw = slurp(catfile($src, 'keywords.h')) =~ /^#\s*define\s+KEY_(\w+)/mg;
        $from = 'keywords.h';
    }
    my %have = map { $_ => 1 } grep { !/^-/ } @{ $KW{Functions} }, @{ $KW{Barewords} };
    compare("keywords ($from)", \@kw, \%have,
            reverse => 'error', have_name => '@Functions, @Barewords');
}

# --- builtin functions and non-function keywords from perlfunc
if (my @pod = slurp_lines(catfile($src, 'pod', 'perlfunc.pod'))) {
    my (@funcs, @filetests);
    my $section = '';
    my $in_filetest = 0;
    for (@pod) {
        if (/^=head2\s+(.*)/) { $section = $1; next }
        if ($section =~ /^Perl Functions by Category/) {
            push @funcs, /C<(\w+)(?:E<sol>|\/)*>/g;
        }
        elsif ($section =~ /^Non-function Keywords/) {
            push @funcs, $1 if /^=item\s+(\w+)\s*$/;
        }
        elsif ($section =~ /^Alphabetical Listing/) {
            if (/^=item\s+(\S+)/) { $in_filetest = $1 eq '-X' }
            push @filetests, /X<(-[A-Za-z])>/g if $in_filetest;
        }
    }
    my %have = map { $_ => 1 }
        @{ $KW{Functions} }, @{ $KW{Barewords} }, @{ $KW{BarewordsExtra} };
    compare('functions and keywords (pod/perlfunc.pod)', \@funcs, \%have,
            have_name => '@Functions, @Barewords, @BarewordsExtra');
    my %ft = map { $_ => 1 } grep { /^-/ } @{ $KW{Functions} };
    compare('filetest operators (pod/perlfunc.pod -X)', \@filetests, \%ft,
            reverse => 'error', have_name => '@Functions');
}
else { skipped('pod/perlfunc.pod') }

# --- special variables and filehandles from perlvar
if (my @pod = slurp_lines(catfile($src, 'pod', 'perlvar.pod'))) {
    my (@vars, @fhs, %deprecated);
    my $section = '';
    for (@pod) {
        if (/^=head2\s+(.*)/) { $section = $1; next }
        next unless /^=item\s+(.*?)\s*$/;
        my $item = $1;
        if ($item =~ /^([\$\@%](?:\{\^\w+\}|\^\w+|\w+|[^\s\w]))$/) {
            my $v = norm_var($1);
            push @vars, $v;
            $deprecated{$v} = 1 if $section =~ /deprecated|removed/i;
        }
        elsif ($section =~ /filehandles/i && $item =~ /^[A-Z]+$/) {
            push @fhs, $item;
        }
    }
    my %have = map { $_ => 1 } @{ $KW{Scalars} }, @{ $KW{Arrays} }, @{ $KW{Hashes} };
    compare('special variables (pod/perlvar.pod)', \@vars, \%have,
            reverse => 'info', have_name => '@Scalars, @Arrays, @Hashes',
            optional => \%deprecated);
    compare('filehandles (pod/perlvar.pod)', \@fhs, $in{Filehandles},
            have_name => '@Filehandles');
}
else { skipped('pod/perlvar.pod') }

# sigil-less names of all variables, for sources not telling the sigil
my %varname = map { (my $n = $_) =~ s/^[\$\@%]//; $n => 1 }
    @{ $KW{Scalars} }, @{ $KW{Arrays} }, @{ $KW{Hashes} };

# --- English aliases
if (my $code = slurp(catfile($src, 'lib', 'English.pm'))) {
    my @names = $code =~ /^\s*\*(\w+)\s*=\s*\*/mg;
    compare('English names (lib/English.pm), any sigil', \@names, \%varname,
            have_name => '@Scalars, @Arrays, @Hashes');
}
else { skipped('lib/English.pm') }

# --- caret variables magicalized in gv.c
if (my $code = slurp(catfile($src, 'gv.c'))) {
    my @names;
    while ($code =~ /"\\(0[0-3][0-7])([A-Z_0-9]+)"/g) {
        push @names, '^' . chr(oct($1) + 64) . $2;
    }
    push @names, map { "^$_" }
        $code =~ m{case\s+'\\0[0-3][0-7]':\s*/\*[^*]*?\$\^([A-Z])(?![A-Z_])}g;
    compare('caret variables (gv.c), any sigil', \@names, \%varname,
            have_name => '@Scalars, @Arrays, @Hashes');
}
else { skipped('gv.c') }

# --- methods called by the core: tie, PerlIO::via, threads, @INC hooks, ...
{
    my @methods;
    if (my $sv_h = slurp(catfile($src, 'sv.h'))) {
        # only the SV_CONST(name) table, not the SV_CONST_RETURN flag
        push @methods, $1 =~ /^#\s*define\s+SV_CONST_([A-Z_]+)\s+\d+/mg
            if $sv_h =~ /define\s+SV_CONST\(name\)(.*?)SV_CONSTS_COUNT/s;
    }
    my @c = (glob(catfile($src, '*.c')), glob(catfile($src, 'ext', '*', '*.xs')),
             glob(catfile($src, 'dist', '*', '*.xs')));
    for my $file (@c) {
        my $code = slurp($file);
        push @methods,
            $code =~ /\b(?:gv_fetchmeth\w*|call_method|method_named)\s*\([^;]*?"([A-Z][A-Z_0-9]+)"/g;
    }
    if (my $via = slurp(catfile($src, 'ext', 'PerlIO-via', 'via.xs'))) {
        push @methods, $via =~ /MYMethod\(([A-Z]\w*)\)/g;
        push @methods, $via =~ /PerlIOVia_method\(aTHX_\s*\w+,\s*"([A-Z]+)"/g;
    }
    my %have = map { $_ => 1 } @{ $KW{TieIOMethods} }, @{ $KW{UNIVERSALMethods} },
        grep { /^[A-Z]/ } @{ $KW{Functions} };
    compare('methods called by the core (sv.h, *.c, *.xs)', \@methods, \%have,
            have_name => '@TieIOMethods, @UNIVERSALMethods, @Functions',
            reverse => 'info', rev_have => $in{TieIOMethods},
            rev_name => '@TieIOMethods');
}

# --- UNIVERSAL methods
{
    my @methods;
    for my $f (qw(universal.c vxs.inc)) {
        my $code = slurp(catfile($src, $f)) or next;
        push @methods, $code =~ /"UNIVERSAL::(\w+)"/g;
    }
    my %have = (%{ $in{UNIVERSALMethods} }, %{ $in{BarewordsExtra} });
    compare('UNIVERSAL methods (universal.c, vxs.inc)', \@methods, \%have,
            have_name => '@UNIVERSALMethods, @BarewordsExtra',
            reverse => 'error', rev_have => $in{UNIVERSALMethods},
            rev_name => '@UNIVERSALMethods');
}

# --- Exporter
{
    my @syms;
    for my $f (qw(Exporter.pm Exporter/Heavy.pm)) {
        my $file = catfile($src, qw(dist Exporter lib), split m{/}, $f);
        $file = catfile($src, 'lib', split m{/}, $f) unless -f $file;
        my $code = slurp($file) or next;
        $code =~ s/^__END__\n.*//ms;
        $code =~ s/^=\w+.*?^=cut\s*$//msg;
        push @syms, $code =~ /^sub\s+(\w+)/mg;
        while ($code =~ /([\@%])\{\s*"\$\{?\w+\}?\\?::(EXPORT\w*)"\s*\}/g) {
            push @syms, "$1$2";
        }
    }
    my %have = (%{ $in{ExporterSymbols} }, %{ $in{BarewordsExtra} });
    compare('Exporter symbols (dist/Exporter)', \@syms, \%have,
            have_name => '@ExporterSymbols, @BarewordsExtra',
            reverse => 'info', rev_have => $in{ExporterSymbols},
            rev_name => '@ExporterSymbols');
}

exit($failed ? 1 : 0);

# ----------------------------------------------------------------------

sub compare {
    my ($title, $found, $have, %arg) = @_;
    my %seen;
    my @found = grep { !$seen{$_}++ } @$found;
    unless (@found) { skipped($title); return }
    # missing optional (deprecated) items are reported, but no failure
    my $opt_set = $arg{optional} || {};
    my @missing = grep { !$have->{$_} } @found;
    $failed += grep { !$opt_set->{$_} } @missing;
    @missing = map { $opt_set->{$_} ? "$_ (deprecated)" : $_ } @missing;
    my $rev_have = $arg{rev_have} || $have;
    my $rev_name = $arg{rev_name} || $arg{have_name};
    my @extra = $arg{reverse} ? grep { !$seen{$_} } sort keys %$rev_have : ();
    $failed += @extra if $arg{reverse} && $arg{reverse} eq 'error';
    printf "%s: %d %s\n", $title, scalar @found,
        (@missing || @extra) ? 'found' : 'found, all ok';
    report_list("  missing in $arg{have_name}:", @missing) if @missing;
    report_list("  only in $rev_name:", @extra)
        if @extra && !($opt{quiet} && $arg{reverse} eq 'info');
}

sub report_list {
    my ($label, @list) = @_;
    my $line = $label;
    for (@list) {
        if (length($line) + length($_) + 1 > 78) { print "$line\n"; $line = ' ' x 4 }
        $line .= " $_";
    }
    print "$line\n";
}

sub skipped { print "$_[0]: skipped, nothing found\n" }

sub norm_var {
    my $v = shift;
    $v =~ s/^([\$\@%])\{(\^\w+)\}$/$1$2/;
    return $v;
}

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return scalar <$fh>;
}

sub slurp_lines { my $s = slurp(shift); return split /\n/, $s }

sub checkout_version {
    my $src = shift;
    my $h = slurp(catfile($src, 'patchlevel.h')) or return;
    my ($r) = $h =~ /^#\s*define\s+PERL_REVISION\s+(\d+)/m;
    my ($v) = $h =~ /^#\s*define\s+(?:PERL_VERSION|PATCHLEVEL)\s+(\d+)/m;
    my ($s) = $h =~ /^#\s*define\s+(?:PERL_SUBVERSION|SUBVERSION)\s+(\d+)/m;
    return unless defined $v;
    return sprintf '%d.%03d%03d', $r // 5, $v, $s // 0;
}

# accept 5.045004, 5.45.4 and v5.45.4
sub numify {
    my $v = shift;
    $v =~ s/^v//;
    my @p = split /\./, $v;
    return $v if @p <= 2;
    return sprintf '%d.%03d%03d', @p;
}

sub pretty_version {
    my $v = shift;
    my ($r, $rest) = split /\./, $v;
    $rest .= '0' x (6 - length $rest);
    return join '.', $r, 0 + substr($rest, 0, 3), 0 + substr($rest, 3, 3);
}

sub is_cperl {
    my $src = shift;
    return slurp(catfile($src, 'config_h.SH')) =~ /\bUSE_CPERL\b/ ? 1 : 0;
}

# Evaluate Keywords.pm as if run by the checkout's perl: replace the
# $] version comparisons and $CPERL with the checkout's values, and load
# it into a private package.
sub load_keywords {
    my ($file, $version, $cperl) = @_;
    my $code = slurp($file) or die "Can't read $file\n";
    $code =~ s/^package B::Keywords;/package B::Keywords::Scanned;/m
        or die "$file: no 'package B::Keywords;' found\n";
    $code =~ s/\$\](?=\s*(?:[<>]=?|[!=]=))/$version/g;
    $code =~ s/^(my \$CPERL\s*=).*$/$1 $cperl;/m
        or die "$file: no 'my \$CPERL' found\n";
    {
        local $^W = 0;
        eval qq{#line 1 "$file"\n$code};
        die "Can't load $file: $@" if $@;
    }
    no strict 'refs';
    my %kw = (VERSION => [ ${'B::Keywords::Scanned::VERSION'} ]);
    for (qw(Scalars Arrays Hashes Filehandles Functions Barewords BarewordsExtra
            TieIOMethods UNIVERSALMethods ExporterSymbols)) {
        $kw{$_} = [ @{"B::Keywords::Scanned::$_"} ];
    }
    return %kw;
}

__END__

=head1 NAME

scan-keywords.pl - compare a perl source checkout against B::Keywords

=head1 SYNOPSIS

  author/scan-keywords.pl [options] /path/to/perl5

  Options:
    -k, --keywords FILE      B/Keywords.pm to check (default: lib/B/Keywords.pm)
    -V, --perl-version VER   override the checkout version (5.045004 or 5.45.4)
        --[no-]cperl         override cperl detection (config_h.SH USE_CPERL)
    -q, --quiet              suppress informational "only in" lists
    -h, --help               this help

=head1 DESCRIPTION

Extracts keywords, special variables, filehandles and method names called
by the core from a perl (or cperl) source checkout and reports what is
missing in, or only present in, the lists of F<lib/B/Keywords.pm>.

The version-dependent lists of B::Keywords are evaluated for the version
of the checkout (from F<patchlevel.h>), not for the perl running this
script.

Sources scanned:

=over

=item F<regen/keywords.pl> (or F<keywords.pl>, F<keywords.h>)

The tokenizer keywords, against C<@Functions> and C<@Barewords>, both ways.

=item F<pod/perlfunc.pod>

Functions by category and non-function keywords, and the C<-X> filetest
operators.

=item F<pod/perlvar.pod>

Special variables and filehandles.

=item F<lib/English.pm>, F<gv.c>

English aliases and magical caret variables, matched with any sigil.

=item F<sv.h>, F<*.c>, F<ext/*/*.xs>, F<dist/*/*.xs>

Method names the core calls (tie, PerlIO::via, CLONE, @INC hooks, ...).

=item F<universal.c>, F<vxs.inc>, F<dist/Exporter>

UNIVERSAL methods and Exporter symbols.

=back

Exits with 1 when anything is missing, or when a tokenizer keyword,
filetest or UNIVERSAL method in B::Keywords is not in the checkout.

=cut
