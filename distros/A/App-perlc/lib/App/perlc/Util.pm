package App::perlc::Util;

use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        all
        any
        args_for_spawn
        cmd_output
        lazy_confess
        lazy_decode_json
        lazy_longmess
        lib_root_for_module
        natural_sort_cmp
        perl_file_to_pkg
        perl_literal
        perl_pkg_to_file
        perl_quote
        running_perl
        shell_quote
        throw_usage_error
        whole_word_regex
    );
}

# No dependencies, test enforces: loads in compile check of others' repos,
# where any module here could hide their missing use
use Exporter qw(import);    # first: guards against a future circular use

# Lazy subs: each loads its module only when called, as Util loads nothing
# else, then goto, so it acts as a direct call, its caller's line and all.

sub lazy_confess {
    require Carp;

    goto &Carp::confess;
}

# Decoding runs at build, never in compile check, so JSON::PP never loads there
sub lazy_decode_json {
    require JSON::PP;

    goto &JSON::PP::decode_json;
}

sub lazy_longmess {
    require Carp;

    goto &Carp::longmess;
}

# A mistake of the user's: perlc prints it, pointing to --help.  UsageError
# loaded only when thrown, so never in checked process.
sub throw_usage_error {
    my $message = shift;

    require App::perlc::UsageError;

    return App::perlc::UsageError->throw($message);
}

# all and any: as List::Util's, which has them only from 1.33, newer than any
# perl before 5.20 ships

# True if $code is true for every item, each in $_; true for no items
sub all(&@) {    ## no critic (ProhibitSubroutinePrototypes RequireArgUnpacking) called as all { ... } @items
    my $code = shift;

    for (@_) {
        return 0 if !$code->();
    }

    return 1;
}

# True if $code is true for some item, each in $_; false for no items
sub any(&@) {    ## no critic (ProhibitSubroutinePrototypes RequireArgUnpacking) called as any { ... } @items
    my $code = shift;

    for (@_) {
        return 1 if $code->();
    }

    return 0;
}

# Full path of the perl running this.
#
# $^X usually is that, but not always: it can be just what was typed to start
# perl, such as ./perl or perl.  Seen on macOS before Perl 5.16; newer Perls do
# it too where the system can't tell them their own path.
#
# Call it before changing directory or PATH, as either changes what those mean.
sub running_perl {
    require File::Spec;    # only when called, as Util loads nothing else

    my $is_bare_name = ( File::Spec->splitpath($^X) )[1] eq '';
    my ($perl_on_path)
        = $is_bare_name
        ? grep {-f} map { File::Spec->catfile( $_, $^X ) } File::Spec->path
        : ();

    # Also when found on PATH, which can have a relative directory
    my $running_perl = File::Spec->rel2abs( $perl_on_path || $^X );

    return $running_perl;
}

# Command for system LIST or open3, so the program gets each argument as
# given.  On Windows perl joins them into one command line, which the program
# splits again by the C runtime's rules, losing quotes and splitting at
# spaces: each argument quoted for those rules there.  The program is left as
# is, as perl finds it by that name.
#
#     system args_for_spawn( $^X, '-e', $code );
sub args_for_spawn {
    my ( $program, @args ) = @_;

    require Config;    # only when called, as Util loads nothing else

    return ( $program, @args ) if $Config::Config{osname} ne 'MSWin32';    ## no critic (ProhibitPackageVars) Config's hash, as loaded by require

    my @quoted_args;

    for my $arg (@args) {
        # Backslashes before a quote doubled, and the quote escaped
        ( my $quoted_arg = $arg ) =~ s{(\\*)"}{$1$1\\"}g;

        # Trailing backslashes doubled, so the closing quote stays a quote
        $quoted_arg =~ s{(\\+)\z}{$1$1};

        push @quoted_args, qq{"$quoted_arg"};
    }

    return ( $program, @quoted_args );
}

# STDOUT of shell command cmd, run from working_dir, so a relative script path
# works from any cwd.  STDERR passes through.  Dies if it fails, message
# lowercase, for caller to prefix its option.
sub cmd_output {
    my %args = @_;

    my $cmd         = delete $args{cmd}         or lazy_confess('cmd is required');
    my $working_dir = delete $args{working_dir} or lazy_confess('working_dir is required');

    lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

    require Config;    # only when called, as Util loads nothing else
    require Cwd;

    # Checked, as chdir undef would go to $HOME
    my $cwd = Cwd::getcwd() or die "unable to find the cwd: $!\n";

    chdir $working_dir
        or die "unable to chdir to $working_dir: $!\n";

    # Always the shell: qx{} skips it for commands without metacharacters.  On
    # Windows, cmd.exe as perl runs it, which passes the command on unquoted.
    my @shell_cmd = $Config::Config{osname} eq 'MSWin32'    ## no critic (ProhibitPackageVars) Config's hash, as loaded by require
        ? ( 'cmd.exe', '/x/d/c', $cmd )
        : ( '/bin/sh', '-c', $cmd );

    my $output;
    my $is_started  = open my $fh, '-|', @shell_cmd;
    my $start_error = $!;

    if ($is_started) {
        $output = do { local $/ = undef; <$fh> };
        close $fh;    ## no critic (RequireCheckedClose) a failed command is reported from $? below
    }

    my $status = $?;

    chdir $cwd
        or die "unable to chdir back to $cwd: $!\n";

    die "$cmd could not be run: $start_error\n" if !$is_started;

    if ($status) {
        my $reason = $status & 127 ? "died with signal @{[ $status & 127 ]}" : "exited with status @{[ $status >> 8 ]}";

        die "$cmd $reason\n";
    }

    return $output;
}

sub natural_sort_cmp {
    my ( $string_a, $string_b ) = @_;

    my ( $padded_string_a, $padded_string_b ) = ( $string_a, $string_b );

    # Zero-pad digit runs to 8, so numbers sort by value
    for ( $padded_string_a, $padded_string_b ) {
        s{(?<!\d)(?=(\d+))}{ '0' x (8 - length $1) }eg;
    }

    return $padded_string_a cmp $padded_string_b;
}

sub perl_file_to_pkg {
    my $pkg = my $file = shift;

    $pkg =~ s{\A\.(?:/|\z)}{};

    if ( $pkg ne '' ) {
        $pkg =~ s{\.pm\z}{} or $pkg =~ s{[/]*\z}{/};
        $pkg =~ s{/}{::}g;
    }

    return $pkg;
}

sub perl_pkg_to_file {
    my $file = my $pkg = shift;

    $file =~ s{::\z}{} or $file .= ".pm";
    $file =~ s{::}{/}g;

    return $file;
}

# Lib dir of module $file (relative path): path minus file of first package
# in $content matching it.  '.' if $file is that file; undef if none matches.
#
#     lib_root_for_module( 'lib/Foo/Bar.pm', "package Foo::Bar;\n" );    # lib
sub lib_root_for_module {
    my ( $file, $content ) = @_;

    while ( $content =~ /^[ \t]*package[ \t]+([A-Za-z_]\w*(?:::\w+)*)/mgx ) {
        my $pkg_file = perl_pkg_to_file($1);

        if ( $file eq $pkg_file ) {
            return '.';
        }

        if ( my ($root) = $file =~ m{\A(.+)/\Q$pkg_file\E\z}x ) {
            return $root;
        }
    }

    return;
}

# Perl literal of plain data, for generated code: one line, the same for the
# same data, safe for any string
#
#     perl_literal( { b => 1, a => "x\ty" } );    # {a => "x\ty",b => 1}
sub perl_literal {
    my ($value) = @_;

    require Data::Dumper;    # only when called, as Util loads nothing else

    local $Data::Dumper::Indent    = 0;
    local $Data::Dumper::Quotekeys = 0;
    local $Data::Dumper::Sortkeys  = 1;
    local $Data::Dumper::Terse     = 1;
    local $Data::Dumper::Useqq     = 1;

    my $literal = Data::Dumper::Dumper($value);
    return $literal;
}

# Perl single-quoted string literal, for generated code
#
#     perl_quote(q{it's});    # 'it\'s'
sub perl_quote {
    my $string = shift;

    ( my $escaped_string = $string ) =~ s{([\\'])}{\\$1}g;
    my $quoted_string = "'$escaped_string'";

    return $quoted_string;
}

# Shell quote, unless plainly safe as is
sub shell_quote {
    my $string = shift;

    if ( $string =~ m{\A[\w./:=,+\@%-]+\z} ) {
        return $string;
    }

    $string =~ s/'/'\\''/g;

    return "'$string'";
}

# Regex matching $word as a whole word, taken literally
#
#     'My::Setup=DATABASE' =~ whole_word_regex('DATABASE');    # true
sub whole_word_regex {
    my $word = shift;

    my $whole_word_regex = qr/\b\Q$word\E\b/x;

    return $whole_word_regex;
}

1;

__END__
