package App::SlimPacker;
use strict;
use warnings;
use App::SlimPacker::Minify qw(
    process process_deps minify_file name_gen needs_space
    module_deps collect_bundle_globals
    rename_module_name rename_module_path
);
use Exporter 'import';
our $VERSION = '0.15';
our @EXPORT_OK = qw(
    process process_deps minify_file name_gen needs_space
    pack_string perl_switches plugin_search_paths inline_plugins
    module_deps collect_bundle_globals
    rename_module_name rename_module_path
);

# Build a perl program from -m/-M/-e/-E switch arguments, perl-binary style.
#   perl_switches(\@m, \@M, \@e, \@E) -> program text
#   -m Foo          -> use Foo ();
#   -M Foo          -> use Foo;
#   -M Foo=bar,baz  -> use Foo qw(bar baz);
#   -M Foo=5.010    -> use Foo 5.010;
#   -M 5.010        -> use 5.010;
#   -E CODE         -> use feature qw(:all); CODE
sub perl_switches {
    my ($m, $M, $e, $E) = @_;
    $_ ||= [] for ($m, $M, $e, $E);
    my @out;
    for my $arg (@$m) { push @out, _use_line($arg, 0) }
    for my $arg (@$M) { push @out, _use_line($arg, 1) }
    # perl -E enables all features; the ':all' bundle only exists from perl
    # 5.16, so fall back to ':5.10' (say/state/switch) on older perls.
    if (@$E) { push @out, q{BEGIN{require feature;eval{feature->import(':all');1}or feature->import(':5.10')}} }
    if (@$e || @$E) { push @out, join("\n", @$e, @$E) }
    return join("\n", @out) . "\n";
}

sub _use_line {
    my ($arg, $with_imports) = @_;
    my ($mod, $terms) = $arg =~ /^([^=\s]+)(?:=(.*))?$/;
    die "bad -m/-M argument: '$arg'\n" unless defined $mod;
    $terms = '' unless defined $terms;
    return "use $mod ();" unless $with_imports;
    return "use $mod;" unless length $terms;
    my @t = split /,/, $terms;
    if (@t == 1 && $t[0] =~ /^(?:\d[\d.]*|v[\d.]+)$/) {
        return "use $mod $t[0];";
    }
    return "use $mod qw(@t);";
}

# Extract the Module::Pluggable search_path(s) from a program's
# 'use Module::Pluggable (...)' statement. Returns a hashref of namespace => 1.
sub plugin_search_paths {
    my ($program) = @_;
    my %searched;
    if ($program =~ m{\buse\s+Module::Pluggable\s*\((.*?)\)\s*;}s) {
        my $args = $1;
        while ($args =~ m~search_path\s*=>\s*(?:(\[[^\]]*\])|("[^"]*")|('[^']*')|(q\{[^}]*\}|q\([^)]*\)|q\[[^\]]*\]|q<[^>]*>))~g) {
            my ($array, $double, $single, $q) = ($1, $2, $3, $4);
            my $spec = defined $array ? $array : defined $double ? $double
                     : defined $single ? $single : $q;
            if (defined $array) {
                $searched{$_} = 1 for _quoted_values($array);
            } else {
                my ($v) = _quoted_values($spec);
                $searched{$v} = 1 if defined $v;
            }
        }
    }
    return \%searched;
}

# Pull the string contents out of any common Perl quote form.
sub _quoted_values {
    my ($s) = @_;
    my @v;
    while ($s =~ m~(?:'([^']*)'|"([^"]*)"|q\{([^}]*)\}|q\(([^)]*)\)|q\[([^\]]*)\]|q<([^>]*)>)~g) {
        my @m = grep { defined } ($1, $2, $3, $4, $5, $6);
        push @v, $m[0];
    }
    return @v;
}

# ── Bundle / packing helpers ────────────────────────────────────────

# Quotes that must never be run through B::perlstring()'s blunt double-quoted
# form. Candidate q<delim> delimiters — any punctuation would do, so we use the
# ones least likely to occur in code.  ' and " are excluded (they re-enable
# escaping), \ is excluded (never a delimiter), = is excluded (q= literals
# break on >= => <= inside the content), and the paired brackets ( ) [ ] { } < >
# are excluded because Perl closes them with the *partner* (q<...> closes on >,
# never on <).  All remaining candidates are validated safe with delimiter
# escaping against an adversarial corpus; see pack_string() for the cost rules.
# q-literal delimiter candidates.  `;` is excluded: q;...; is a syntax error
# on perl <= 5.16 (allowed from 5.18), and bundles should run on old perls.
my @_QDELIM = ('^', '~', '|', '?', ',', '!', '#', '&', '-', '+', '*', '/', '%', ':');

# pack_string LITERAL  — shortest exact Perl string literal for arbitrary bytes.
# B::perlstring always emits double quotes and escapes every sigil ("\$x"),
# inflating the bundler's module table by ~15%.  pack_string never uses
# perlstring; content is escaped in place inside quote literals, keeping every
# $ @ % " raw.  Two literal families, priced per byte so the cheaper wins:
#   '...'    cost = 2 (delimiters) + \ occurrences + ' occurrences
#   q<d>...  cost = 3 (q + 2 delimiters) + \ occurrences + <d> occurrences
# because both families must double backslashes (q<d> collapses \\ to \ in
# perl — the same as single quotes do), and each must escape its own delimiter
# character.  ' occurring in code is far more common than ^ (or any other
# candidate), so the q<delim> form wins once the content holds a quote, and on
# a tie the q form is preferred for the same reason.  The delimiter with
# the fewest occurrences is picked — no candidate needs to be absent at all.
# Every form round-trips byte-for-byte; validated against a seeded random
# differential corpus.
sub pack_string {
    my ($s) = @_;
    return "''" if $s eq '';
    my $bs = () = $s =~ /\\/g;
    my $q  = () = $s =~ /'/g;
    my ($best_d, $best_occ) = (undef, length($s) + 1);
    for my $d (@_QDELIM) {
        my $occ = () = $s =~ /\Q$d\E/g;
        ($best_d, $best_occ) = ($d, $occ) if $occ < $best_occ;
    }
    if (3 + $bs + $best_occ <= 2 + $bs + $q) {
        (my $e = $s) =~ s/\\/\\\\/g;
        $e =~ s/\Q$best_d\E/\\$best_d/g;
        return 'q' . $best_d . $e . $best_d;
    }
    (my $e = $s) =~ s/([\\'])/\\$1/g;
    return "'$e'";
}

# Inline a plugin class list into plugins() based on the Module::Pluggable
# search_path(s) in $program and the available $classes (Class::Name => 1).
# Classes are matched one level deep (Module::Pluggable's default), sorted.
# The 'use Module::Pluggable' statement is removed so it never loads. Programs
# without Module::Pluggable (or without a search_path) are returned unchanged.
sub inline_plugins {
    my ($program, $classes) = @_;
    $classes ||= {};
    my $searched = plugin_search_paths($program);
    return $program unless %$searched;

    my @plugins;
    for my $ns (sort keys %$searched) {
        for my $cp (sort grep { m{^\Q$ns\E::[^:]+$} } keys %$classes) {
            push @plugins, $cp;
        }
    }

    my $list = join(',', map { "\"$_\"" } @plugins);
    my $requires = join '', map {
        (my $path = $_) =~ s{::}{/}g; $path .= '.pm'; "require \"$path\";"
    } @plugins;
    $program =~ s{\buse\s+Module::Pluggable\s*\(.*?\)\s*;}{$requires}gs;
    $program =~ s{plugins\(\)}{($list)}gs;
    return $program;
}

=head1 NAME

App::SlimPacker - pack a Perl script and its CPAN modules into one small file

=head1 VERSION

Version 0.15

=head1 SYNOPSIS

    $ cat hello.pl
    use Path::Tiny;
    print path("/tmp")->child("x")->basename, "\n";

    $ slimpack hello.pl -o hello
    slimpack: tracing hello.pl
    hello.pl syntax OK
    slimpack: 11 modules loaded, 1 not core
    slimpack: copying 1 module to a temp fatlib
    slimpack: found 1 module to bundle
    slimpack: minified and renamed 1 module
    slimpack: 1 module and the script: 127.5 KB of source
    slimpack: minified: 20.4 KB
    slimpack: compressed: 7.2 KB
    slimpack: wrote hello (8.0 KB) with the loading code

    $ ./hello
    x

=head1 DESCRIPTION

slimpack turns a Perl script and the CPAN modules it uses into one file
that runs on a plain perl. Copy that file to a server, a container or a
colleague's laptop and run it. Nothing needs installing.

It finds what to pack by compiling the script and seeing which modules
it loads. Only those are packed. Core modules are left out, since every
perl has them; C<--target-perl> says which perl the bundle is for.
Modules found with L<Module::Pluggable> are listed in the bundle
directly, since there is no directory to scan at runtime.

Some modules load others later, while the script runs. Moo does this the
first time C<has> and C<new> run. For those scripts, C<slimpack --run>
runs the script once and packs everything it loaded.

The packed file is small. Comments, POD and whitespace are removed,
variable, sub and package names are shortened across the whole bundle,
and the result is compressed. Each module is unpacked only when the
script loads it.

Most users want the L<slimpack> command. This module holds the
functions it is built from.

=head1 COMPARISON

Sizes in bytes of the same scripts packed with L<App::FatPacker>
0.010008 and slimpack, on perl 5.40.1. The Moo script is packed with
C<--run>. With C<--whole-dists>, slimpack packs every module in the
distributions the script uses, like fatpack, so the Mojo::URL bundle
holds all of Mojolicious.

    Script uses      fatpack   --whole-dists   slimpack
    Path::Tiny        139527            8226       8226
    Moo, Try::Tiny    132828           18628      18844
    Mojo::URL        1092071          121461      14006

The same bundles, gzipped:

    Script uses      fatpack   --whole-dists   slimpack
    Path::Tiny         38821            8031       8031
    Moo, Try::Tiny     38770           18175      18452
    Mojo::URL         256433          118291      13690

On a perl with only core modules, the fatpack and C<--whole-dists> Moo
bundles stop with "Can't locate Sub/Quote.pm": Moo loads it at runtime,
from another distribution.

Startup in milliseconds, the median of 31 runs:

    Script uses      unpacked   fatpack   --whole-dists   slimpack
    Path::Tiny           13.8      14.5            15.3       15.4
    Moo, Try::Tiny       15.4      16.5            17.8       17.7
    Mojo::URL            58.7      64.6            60.3       59.3

Size of the Mojo::URL bundle after each step, in bytes:

    Step                                    Bytes   Options
    modules and script concatenated         93671   --no-minify --no-compress
    comments, POD and whitespace removed    36560   --no-compress, no renaming
    variables renamed                       31774
    subs renamed                            30209
    packages renamed                        30077   --no-compress
    compressed, base64                      17886   --no-binary
    compressed, binary                      14012   (the default)

=head1 LIMITATIONS

=over

=item * XS modules can't be packed, as with any fatpacker. slimpack
leaves them out with a warning; install them on the target.

=item * A module loaded while the script runs is only packed with
C<--run>, C<--include> or C<--whole-dists>.

=item * Data files that a module reads from beside itself are not packed.
Copy them next to the bundle in the same layout; see
L<slimpack/DATA FILES>.

=item * Code that builds package or sub names at runtime (string
C<eval>, symbolic references) may not find renamed names. Pack it with
C<--no-rename-modules> or C<--no-rename-subs>.

=back

=head1 USING THE MODULE

    use App::SlimPacker qw(minify_file pack_string);

    print minify_file('Greet.pm'), "\n";
    print pack_string(q{print 'hi', "\n";}), "\n";

With this F<Greet.pm>:

    package Greet;
    # say hello
    sub hello {
        my ($name) = @_;
        return "Hello, $name";
    }
    1;

it prints:

    package Greet;sub hello{my($c)=@_;return "Hello, $c";}1;
    q^print 'hi', "\\n";^

L<App::SlimPacker::Minify> has the minifier itself; its functions are
re-exported here.

=head1 EXPORTS

Nothing by default.  Import what you need:

    use App::SlimPacker qw(pack_string inline_plugins);

=head1 FUNCTIONS

=head2 pack_string($literal)

Returns the shortest exact Perl string literal for an arbitrary byte string.
Used by the bundler to embed minified module sources, where
L<B::perlstring> would double-quote and escape every sigil (C<"\$x">,
C<"\@_">), inflating the bundle by ~15%.  pack_string never uses perlstring;
content is escaped in place inside quote literals, keeping C<$ @ % "> raw.

Two literal families are priced so the cheaper wins:

=over 4

=item *

C<'...'> -- cost 2 (delimiters) + backslash occurrences + single-quote
occurrences, since both C<'> and C<\> must be escaped;

=item *

a C<q<delim>> literal -- delimiter chosen from C<^ ~ | ? , ! # & - + * / % :>,
the candidate occurring fewest times in the content.  Cost 3 + backslash
occurrences + delimiter occurrences, since backslashes and the delimiter
character must be escaped.  C<=> is excluded (a C<q=...=> literal breaks when
the content contains a comparison like C< >= >), as are C<< < >> and C<< > >>
(paired delimiters already close on C<< > >>, so C<q<< ... >> > cannot nest);
every candidate above is validated safe with escaping.

=back

C<'> occurs far more often in code than C<^> or any other candidate, so the
q<delim> form wins as soon as the content holds a quote, and wins ties for the
same reason.  No candidate needs to be absent: its occurrences are simply
escaped (C<\^>).  The returned literal always C<eval>s back to the exact
input bytes.

=head2 plugin_search_paths($program)

Extracts C<Module::Pluggable> search paths from a program's
C<use Module::Pluggable (...)> statement.  Returns a hashref of
C<< namespace => 1 >>.

=head2 inline_plugins($program, \%classes)

Inlines a plugin class list into C<plugins()> calls based on the
C<Module::Pluggable> search paths in C<$program> and the available classes
(hashref of C<< Class::Name => 1 >>).  Classes are matched one level deep
(Module::Pluggable's default), sorted.  The C<use Module::Pluggable> statement
is removed so it never loads at runtime.

Returns the modified program text.  Programs without C<Module::Pluggable> or
without a C<search_path> are returned unchanged.

=head2 perl_switches(\@m, \@M, \@e, \@E)

Builds a Perl program string from C<-m>/C<-M>/C<-e>/C<-E> switch arguments
(perl-binary style).  Returns the program text with appropriate C<use>
statements prepended.

=head1 AUTHOR

Nicolas Mendoza, C<< <mendoza at pvv.ntnu.no> >>

=head1 LICENSE AND COPYRIGHT

This software is licensed under the Artistic License 2.0.  See the F<LICENSE>
file in this distribution for the full text.

=head1 SEE ALSO

L<App::SlimPacker::Minify>, L<slimpack>, L<PPI>, L<App::FatPacker>

=cut

1;
