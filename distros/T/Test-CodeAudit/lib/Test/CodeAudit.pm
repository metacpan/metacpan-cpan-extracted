package Test::CodeAudit;

use 5.008001;
use strict;
use warnings;

our $VERSION = '0.043';

BEGIN {
    ## no critic (Modules::ProhibitAutomaticExportation ClassHierarchies::ProhibitExplicitISA Variables::RequireLocalizedPunctuationVars)

    # Export assertion by default, like Test::More
    our @EXPORT = qw(
        code_audit_ok
    );

    # Global, and not use parent, which isn't core before 5.10.1
    our @ISA = qw(
        Exporter::Tiny
    );
}

use Carp qw(confess);
use Encode qw(decode FB_CROAK LEAVE_SRC);
use English qw(-no_match_vars);
use Exporter::Tiny 1.000000 ();
use File::Find ();
use Path::Tiny qw(path);
use Test::Builder;

# re's is_regexp and regexp_pattern, new in 5.10; on 5.8, stand-ins
BEGIN {
    if ( $] >= 5.010 ) {
        require re;
        re->import(qw(is_regexp regexp_pattern));
        *_with_m = \&_with_m_from_regexp_pattern;
    } else {
        *is_regexp = sub { ref $_[0] eq 'Regexp' };
        *_with_m   = \&_with_m_from_stringified;
    }
}

# use Test::CodeAudit code_audit_ok => \%defaults: code_audit_ok with
# defaults for the args saying what to search, under the call's own. Called
# by Exporter::Tiny for each import; -as and the like are its own.
sub _generate_code_audit_ok {    ## no critic (Subroutines::ProhibitUnusedPrivateSubroutines) called by Exporter::Tiny
    my ( $class, $name, $import_args ) = @_;

    my %defaults = map { $_ => $import_args->{$_} } grep { !/\A-/ } keys %{ $import_args || {} };

    return \&code_audit_ok if !%defaults;

    my @search_args   = qw(root find_root paths exclude_paths skip_named include_exts exclude_exts);
    my %is_search_arg = map { $_ => 1 } @search_args;

    if ( my @unrecognized = grep { !$is_search_arg{$_} } sort keys %defaults ) {
        confess "Unrecognized defaults for $name: @unrecognized; defaults are only for " . join ', ', @search_args;
    }

    # Checks needing no root die now, at the use line
    if ( defined $defaults{paths} ) {
        _process_paths( $defaults{paths} );
    }

    _process_skip_named( $defaults{skip_named} );
    _process_exts( $defaults{include_exts} );
    _process_exts( $defaults{exclude_exts} );

    # goto: no frame of its own, so ok() reports, and the calling file is,
    # the caller's
    my $code_audit_ok_with_defaults = sub {
        unshift @_, %defaults;
        goto &code_audit_ok;
    };

    return $code_audit_ok_with_defaults;
}

# Exporter::Tiny takes an unknown tag, such as -find_root from before 0.033,
# as an option for a subclass, and imports nothing: die instead. Its own
# tags pass.
sub _exporter_expand_tag {    ## no critic (Subroutines::ProhibitUnusedPrivateSubroutines) called by Exporter::Tiny
    my ( $class, $name, @rest ) = @_;

    my %is_exporter_tiny_tag = map { $_ => 1 } qw(all default lexical);

    if ( !$is_exporter_tiny_tag{$name} ) {
        confess "Unrecognized import tag: $name";
    }

    return $class->SUPER::_exporter_expand_tag( $name, @rest );
}

# Root markers, in priority order, and test dirs whose parent is root when
# no marker. Private; shared with tests so they need not copy the lists.
sub _ROOT_MARKERS {
    my @build_files = qw(Makefile.PL Build.PL dist.ini cpanfile MANIFEST);
    return ( _VCS_ROOT_MARKERS(), @build_files );
}
sub _TEST_DIRS { return qw(t xt qa) }

# Version-control dirs, never searched below a given dir. Kept apart by
# where they live: once at repo root, so they mark it; or in every dir (CVS,
# .svn before Subversion 1.7), so the nearest is never the root.
sub _VCS_ROOT_MARKERS      { return qw(.git .hg .bzr) }
sub _VCS_DIRS_IN_EVERY_DIR { return qw(.svn CVS) }

sub code_audit_ok {
    my %args = @_;

    my $given_root          = delete $args{root};
    my $given_find_root     = delete $args{find_root};
    my $paths               = delete $args{paths};
    my $exclude_paths       = delete $args{exclude_paths};
    my $skip_named          = delete $args{skip_named};
    my $include_exts        = delete $args{include_exts};
    my $exclude_exts        = delete $args{exclude_exts};
    my $pattern             = delete $args{pattern};
    my $unless_file_matches = delete $args{unless_file_matches};
    my $unless_line_matches = delete $args{unless_line_matches};
    my $rules               = delete $args{rules};
    my $name                = delete $args{name};

    confess 'paths is required, in the call or the defaults given with the import' if !defined $paths;
    confess "Unrecognized parameters: @{[ sort keys %args ]}"                      if keys %args;

    my $calling_file = _file_calling_code_audit_ok();
    my $find_root    = _process_find_root($given_find_root);

    my ( $root, $root_found_from ) = _process_root(
        root         => $given_root,
        find_root    => $find_root,
        calling_file => $calling_file,
    );

    my @given_paths = _process_paths($paths);

    my @search_paths = _process_paths_with_root(
        paths           => \@given_paths,
        root            => $root,
        root_found_from => $root_found_from,
    );

    my %excluded_identities = _process_exclude_paths(
        exclude_paths   => $exclude_paths,
        root            => $root,
        root_found_from => $root_found_from,
        calling_file    => $calling_file,
    );

    my @skipped_names = _process_skip_named($skip_named);
    my $included_exts = _process_exts($include_exts);
    my $excluded_exts = _process_exts($exclude_exts);

    my @rules = _process_rules(
        pattern             => $pattern,
        unless_file_matches => $unless_file_matches,
        unless_line_matches => $unless_line_matches,
        rules               => $rules,
    );

    my $test_name = _process_name( $name, \@rules );

    # Args all valid: a found root is worth a note
    if ( $find_root && !defined $given_root ) {
        _note_root_found_away_from_cwd( $root, $root_found_from );
    }

    my @files = _find_files(
        search_paths        => \@search_paths,
        excluded_identities => \%excluded_identities,
        skipped_names       => \@skipped_names,
        included_exts       => $included_exts,
        excluded_exts       => $excluded_exts,
    );

    # Files breaking a rule, with each rule broken and the line of its
    # first match. Unreadable file dies.
    my @matches = do {
        my @found;

        for my $file (@files) {
            my $text = _decoded_text($file);

            # Broken: pattern matches, and unless_file_matches, if any, doesn't
            my @broken_rules;

            for my $rule (@rules) {
                next if $rule->{unless_file_matches} && $text =~ $rule->{unless_file_matches};

                # Pattern matched last, so match start is its
                if ( $text =~ $rule->{pattern} ) {
                    my $text_before_match = substr $text, 0, $LAST_MATCH_START[0];

                    push @broken_rules, {    #
                        rule => $rule,
                        line => 1 + ( $text_before_match =~ tr/\n// ),
                    };
                }
            }

            next if !@broken_rules;

            push @found, {    #
                file         => $file,
                broken_rules => \@broken_rules,
            };
        }

        @found;
    };

    # Called directly by test, like ok(): default Level reports caller's
    # file and line
    my $tb = Test::Builder->new;
    my $ok = $tb->ok( !@matches, $test_name );

    # Failed: how many files matched what, then file:line of each first
    # match, file relative to root, with the rule broken when more than one
    if ( !$ok ) {
        my @listed;

        for my $match (@matches) {
            my $file      = $match->{file};
            my $file_name = $root->subsumes($file) ? $file->relative($root) : $file;

            for my $broken_rule ( @{ $match->{broken_rules} } ) {
                my $file_line = "$file_name:$broken_rule->{line}";

                if ( @rules == 1 ) {
                    push @listed, $file_line;
                } else {
                    push @listed, "$file_line: $broken_rule->{rule}{name}";
                }
            }
        }

        my $matching
            = @rules == 1
            ? $rules[0]{name}
            : '1 or more of ' . @rules . ' rules';

        my $files  = @files == 1 ? 'file' : 'files';
        my $in     = join ', ', @given_paths;
        my $header = sprintf '  %d of %d %s in %s match %s:', scalar @matches, scalar @files, $files, $in, $matching;

        $tb->diag( join "\n", $header, map {"    $_"} @listed );
    }

    return $ok;
}

{
    # Dir when module loaded. Caller file names recorded relative to it at
    # compile time, so still resolve after test chdirs.
    my $CALLER_FILES_RELATIVE_TO = Path::Tiny->cwd;

    # File that called code_audit_ok, per $Test::Builder::Level: wrapper raises
    # level, gets its caller. Capped at outermost caller. Undef if not a file,
    # as in string eval. Finds code_audit_ok's frame on the stack, so works
    # from any helper depth inside it.
    sub _file_calling_code_audit_ok {
        my $code_audit_ok_sub = __PACKAGE__ . '::code_audit_ok';

        my @caller;
        my $code_audit_ok_frame = 0;
        while (1) {
            @caller = caller($code_audit_ok_frame)
                or confess "_file_calling_code_audit_ok must be called from within $code_audit_ok_sub";

            last if $caller[3] eq $code_audit_ok_sub;
            $code_audit_ok_frame++;
        }

        # Level 1: code_audit_ok's own caller, already in @caller
        for my $builder_level ( reverse 1 .. $Test::Builder::Level ) {
            last if @caller = caller( $code_audit_ok_frame + $builder_level - 1 );
        }

        my $caller_path  = path( $caller[1] )->absolute($CALLER_FILES_RELATIVE_TO);
        my $calling_file = $caller_path->is_file ? $caller_path : undef;

        return $calling_file;
    }
}

# find_root: argument, or the import's default, else TEST_CODEAUDIT_FIND_ROOT
sub _process_find_root {
    my ($given_find_root) = @_;

    my $find_root
        = defined $given_find_root
        ? $given_find_root
        : $ENV{TEST_CODEAUDIT_FIND_ROOT};

    return $find_root ? 1 : 0;
}

# Root, as real path, and how it was chosen: root arg, against cwd if
# relative; else, with find_root, found above calling file; else cwd
sub _process_root {
    my %args = @_;

    my $given_root   = delete $args{root};
    my $find_root    = delete $args{find_root};
    my $calling_file = delete $args{calling_file};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    my $root;
    my $root_found_from;

    if ( defined $given_root ) {
        $root            = path($given_root)->absolute;
        $root_found_from = 'the root given';

    } elsif ($find_root) {
        if ( !$calling_file ) {
            confess 'cannot find the root: the calling file is unknown, as in a string eval; pass root => ...';
        }

        my $caller_dir = $calling_file->parent->realpath;

        # Find root in or above calling file's dir
        my @caller_dir_to_rootdir = ($caller_dir);

        while ( !$caller_dir_to_rootdir[-1]->is_rootdir ) {
            push @caller_dir_to_rootdir, $caller_dir_to_rootdir[-1]->parent;
        }

        # Candidates, best first: dirs with each marker, in marker order,
        # nearest first; then parent of outermost test dir
        my @candidates;

        for my $marker ( _ROOT_MARKERS() ) {
            for my $dir ( grep { $_->child($marker)->exists } @caller_dir_to_rootdir ) {
                push @candidates, {    #
                    dir        => $dir,
                    found_from => "the root found from $marker",
                };
            }
        }

        my %test_dirs = map { $_ => 1 } _TEST_DIRS();

        for my $test_dir ( grep { $test_dirs{ $_->basename } } reverse @caller_dir_to_rootdir ) {
            push @candidates, {    #
                dir        => $test_dir->parent,
                found_from => 'the root found as the parent of ' . $test_dir->basename,
            };
        }

        my $best_candidate = $candidates[0]
            or confess "cannot find the root above $caller_dir; pass root => ...";

        $root            = $best_candidate->{dir};
        $root_found_from = $best_candidate->{found_from};

    } else {
        $root            = Path::Tiny->cwd;
        $root_found_from = 'the current directory';
    }

    if ( !$root->is_dir ) {
        confess "root '$root' is not a directory";
    }

    return ( $root->realpath, $root_found_from );
}

# Root found elsewhere than cwd: say so, once per root, so a surprise root
# shows under prove -v
{
    my %noted_roots;

    sub _note_root_found_away_from_cwd {
        my ( $root, $root_found_from ) = @_;

        return if $root eq Path::Tiny->cwd->realpath;
        return if $noted_roots{$root}++;

        Test::Builder->new->note("code_audit_ok: relative paths resolve against $root, $root_found_from");

        return;
    }
}

# Paths given, as a list: one path or an array of them, at least one
sub _process_paths {
    my ($paths) = @_;

    my @given_paths = ref $paths eq 'ARRAY' ? @$paths : ($paths)
        or confess 'paths must not be an empty list';

    return @given_paths;
}

# Files and dirs to search, as real paths, relative to root or absolute.
# Missing: bug in test file, so die, saying where it was looked for.
sub _process_paths_with_root {
    my %args = @_;

    my $paths           = delete $args{paths};
    my $root            = delete $args{root};
    my $root_found_from = delete $args{root_found_from};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    my @search_paths;

    for my $given (@$paths) {
        my $path = path($given)->absolute($root);

        if ( !$path->exists ) {
            confess path($given)->is_absolute
                ? "path '$given' does not exist"
                : "path '$given' does not exist under $root, $root_found_from";
        }

        push @search_paths, $path->realpath;
    }

    return @search_paths;
}

# Paths to skip, as set of file identities, relative to root or absolute,
# plus calling file: holds the patterns, so would match itself. Missing path
# dies: stale exclusion would silently cover a new file added there later.
sub _process_exclude_paths {
    my %args = @_;

    my $exclude_paths   = delete $args{exclude_paths};
    my $root            = delete $args{root};
    my $root_found_from = delete $args{root_found_from};
    my $calling_file    = delete $args{calling_file};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    my @paths;

    for my $given ( @{ $exclude_paths || [] } ) {
        my $path = path($given)->absolute($root);

        if ( !$path->exists ) {
            confess path($given)->is_absolute
                ? "exclude path '$given' does not exist"
                : "exclude path '$given' does not exist under $root, $root_found_from";
        }

        push @paths, $path;
    }

    push @paths, $calling_file || ();

    my %excluded_identities = map { _file_identity($_) => 1 } @paths;

    return %excluded_identities;
}

# Names of files and dirs to skip. Names, not paths: need not exist, so a
# path here would be an exclusion that never dies when stale.
sub _process_skip_named {
    my ($skip_named) = @_;

    my @skipped_names = @{ $skip_named || [] };

    for my $name (@skipped_names) {
        # Pattern would stringify to a name no file has, so skip nothing
        if ( ref $name ) {
            confess "skip_named entry $name is not a name; skip_named takes names, not patterns";
        }

        if ( $name =~ m{[/\\]} ) {
            confess "skip_named entry '$name' is a path, not a name; use exclude_paths for a path";
        }
    }

    return @skipped_names;
}

# Extension list as set, leading dots stripped; undef if not given
sub _process_exts {
    my ($exts) = @_;

    return if !defined $exts;

    my %is_ext = map { $_ => 1 } map {/\A\.?(.*)\z/s} @$exts;
    return \%is_ext;
}

# Rules: pattern (with its unless_ options) first, as a rule, then rules
# arg. At least one. Unnamed rule named for its pattern.
sub _process_rules {
    my %args = @_;

    my $given_pattern             = delete $args{pattern};
    my $given_unless_file_matches = delete $args{unless_file_matches};
    my $given_unless_line_matches = delete $args{unless_line_matches};
    my $given_rules               = delete $args{rules};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    # Top-level pattern as the first rule, with the unless_ options that need it
    my @pattern_as_rule = do {
        if ( defined $given_unless_file_matches && !defined $given_pattern ) {
            confess 'unless_file_matches requires pattern';
        }

        if ( defined $given_unless_line_matches && !defined $given_pattern ) {
            confess 'unless_line_matches requires pattern';
        }

        my %pattern_rule = (
            pattern             => $given_pattern,
            unless_file_matches => $given_unless_file_matches,
            unless_line_matches => $given_unless_line_matches,
        );

        defined $given_pattern ? \%pattern_rule : ();
    };

    my @given = ( @pattern_as_rule, @{ $given_rules || [] } )
        or confess 'pattern or rules is required';

    my @rules;

    for my $given_rule_ref (@given) {
        my %given_rule          = %$given_rule_ref;
        my $name                = delete $given_rule{name};
        my $pattern             = delete $given_rule{pattern};
        my $unless_file_matches = delete $given_rule{unless_file_matches};
        my $unless_line_matches = delete $given_rule{unless_line_matches};

        confess "rule has unrecognized keys: @{[ sort keys %given_rule ]}" if keys %given_rule;

        confess 'rule pattern must be a Regexp (qr//)' if !is_regexp($pattern);

        if ( defined $unless_file_matches && !is_regexp($unless_file_matches) ) {
            confess 'rule unless_file_matches must be a Regexp (qr//)';
        }

        if ( defined $unless_line_matches && !is_regexp($unless_line_matches) ) {
            confess 'rule unless_line_matches must be a Regexp (qr//)';
        }

        if ( !defined $name ) {
            $name = "$pattern";
        }

        my $pattern_with_m             = _with_m($pattern);
        my $unless_line_matches_with_m = defined $unless_line_matches ? _with_m($unless_line_matches) : undef;

        # unless_line_matches folded into pattern: at start of a line it
        # doesn't match, pattern matches from somewhere on it. Pattern may
        # run on past the line, as its own flags allow.
        my $breaking_pattern
            = defined $unless_line_matches
            ? qr/ ^ (?! [^\n]* $unless_line_matches_with_m ) (?= [^\n]* $pattern_with_m ) /xm
            : $pattern_with_m;

        my %rule = (
            name                => $name,
            pattern             => $breaking_pattern,
            unless_file_matches => ( defined $unless_file_matches ? _with_m($unless_file_matches) : undef ),
        );

        push @rules, \%rule;
    }

    return @rules;
}

# Add /m unless present; keep other modifiers
sub _with_m_from_regexp_pattern {
    my ($re) = @_;

    my ( $pattern, $modifiers ) = regexp_pattern($re);

    if ( $modifiers =~ /m/ ) {
        return $re;    # Nothing to do
    }

    if ( $modifiers !~ /\A[a-z]*\z/ ) {
        confess "unexpected modifiers '$modifiers' on $re";
    }

    # Recompiled from its source, so a code block in it, which its qr//
    # compiled, needs re 'eval' to compile again
    use re qw(eval);

    ## no critic (BuiltinFunctions::ProhibitStringyEval)
    # $pattern interpolated as variable, not code; only checked modifier
    # letters enter source
    my $re_with_m = eval "qr/\$pattern/${modifiers}m";
    ## use critic

    confess "could not add /m to $re: $@" if !$re_with_m;

    return $re_with_m;
}

# _with_m on 5.8, which has no regexp_pattern: move m from the off
# modifiers to the on ones in the stringified form, (?on-off:source)
sub _with_m_from_stringified {
    my ($re) = @_;

    my ( $on, $off, $source ) = "$re" =~ /\A \(\? ([a-z]*) - ([a-z]*) : (.*) \) \z/xs
        or confess "unexpected form of $re";

    if ( $on =~ /m/ ) {
        return $re;    # Nothing to do
    }

    $off =~ tr/m//d;

    # Compiled again from its source, as above
    use re qw(eval);

    my $re_with_m = qr/ (?${on}m-$off:$source) /x;    # x for the group only, which sets its own

    return $re_with_m;
}

# Test name: name arg, else rule names, so a pass shows what was checked
sub _process_name {
    my ( $name, $rules ) = @_;

    if ( !defined $name ) {
        $name = 'code_audit_ok: ' . join ', ', map { $_->{name} } @$rules;
    }

    return $name;
}

# Files to audit, sorted, no dups: given files, and files under given dirs,
# minus excluded paths, and version control and skipped names found below
# them. Files under dirs filtered by extension; given ones not: named, so
# wanted.
sub _find_files {
    my %args = @_;

    my $search_paths        = delete $args{search_paths};
    my $excluded_identities = delete $args{excluded_identities};
    my $skipped_names       = delete $args{skipped_names};
    my $included_exts       = delete $args{included_exts};
    my $excluded_exts       = delete $args{excluded_exts};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    my %found;
    my %is_skipped_name = map { $_ => 1 } _VCS_ROOT_MARKERS(), _VCS_DIRS_IN_EVERY_DIR(), @$skipped_names;
    my %is_given        = map { _file_identity($_) => 1 } @$search_paths;

    my $wanted = sub {
        my $path = path($File::Find::name);

        # Dangling link: nothing to read, and no exclusion can name it
        return if !$path->exists;

        my $identity = _file_identity($path);

        # Version control and skipped names, as build output: not code,
        # unless given as a path to search. Files too, as a .git file in
        # worktrees.
        my $is_skipped = $is_skipped_name{ $path->basename } && !$is_given{$identity};

        if ( $excluded_identities->{$identity} || $is_skipped ) {
            if ( $path->is_dir ) {
                $File::Find::prune = 1;
            }
            return;
        }

        return if !$path->is_file;

        if ( !$is_given{$identity} ) {
            # No extension: matches no listed one
            my $ext = $path->basename =~ /.\.([^.]+)\z/s ? $1 : '';

            return if $included_exts && !$included_exts->{$ext};
            return if $excluded_exts && $excluded_exts->{$ext};
        }

        $found{$path} = $path;
    };

    for my $search_path (@$search_paths) {
        File::Find::find( { no_chdir => 1, wanted => $wanted }, "$search_path" );
    }

    my @files = map { $found{$_} } sort keys %found;

    return @files;
}

# Device and inode, so any spelling of a path that reaches the file matches,
# whatever its case or Unicode normalization. Links followed. Real path if no
# inode, as on Windows Perls that report 0: else all files would be one.
# Lowercased, since Windows' realpath keeps the case it was given and its
# file names ignore case. Callers pass only paths that exist.
sub _file_identity {
    my ($path) = @_;

    my ( $device, $inode ) = stat $path
        or confess "cannot stat '$path': $!";

    my $file_identity
        = $inode
        ? "$device:$inode"
        : lc $path->realpath;

    return $file_identity;
}

# File's text as characters: in encoding its BOM names; else UTF-8 if valid;
# else Latin-1, a char per byte. BOM kept as \x{FEFF}, line endings as is.
sub _decoded_text {
    my ($file) = @_;

    my $bytes = $file->slurp_raw;

    # Explicit LE/BE names: 'UTF-16' and 'UTF-32' would strip BOM. UTF-32LE
    # before UTF-16LE: FF FE 00 00 starts with FF FE. BOMs are bytes, so
    # numeric escapes.
    my @bom_encodings = (    ## no critic (ValuesAndExpressions::ProhibitEscapedCharacters)
        { bom => "\xEF\xBB\xBF",     encoding => 'UTF-8' },
        { bom => "\xFF\xFE\x00\x00", encoding => 'UTF-32LE' },
        { bom => "\x00\x00\xFE\xFF", encoding => 'UTF-32BE' },
        { bom => "\xFF\xFE",         encoding => 'UTF-16LE' },
        { bom => "\xFE\xFF",         encoding => 'UTF-16BE' },
    );

    my ($bom_encoding) = map { $_->{encoding} } grep { index( $bytes, $_->{bom} ) == 0 } @bom_encodings;

    # A false UTF-8 decoding, '' or '0', decodes the same as Latin-1
    my $decoded_text
        = $bom_encoding
        ? decode( $bom_encoding, $bytes )
        : eval { decode( 'UTF-8', $bytes, FB_CROAK | LEAVE_SRC ) } || decode( 'ISO-8859-1', $bytes );

    return $decoded_text;
}

1;

__END__

=head1 NAME

Test::CodeAudit - Test that a pattern appears nowhere in your code

=head1 SYNOPSIS

    # t/code-audit.t
    use Test::More tests => 2;
    use Test::CodeAudit;

    # Start child processes with safe_fork(), which wraps fork() in our
    # boilerplate for starting a new process.
    code_audit_ok(
        name                => 'Always use safe_fork() over fork()',
        paths               => [ 'lib', 'bin' ],
        exclude_paths       => [ 'lib/Legacy', 'lib/Process/Fork.pm' ],
        pattern             => qr/^[^#]*\bfork\(\)/,
        unless_line_matches => qr/# safe_fork exception/,
    ) or diag 'Use safe_fork(); add "# safe_fork exception" if you truly need fork().';

    # Make temporary directories with Test::TempDir::Tiny, which keeps them
    # after a failed test, so you can see what went wrong.
    code_audit_ok(
        name  => 'tests make their temp directories with Test::TempDir::Tiny',
        paths => 't',
        rules => [
            {   name    => 'Path::Tiny->tempdir or ->tempfile',
                pattern => qr/\bPath::Tiny\s*->\s*temp(?:dir|file)\b/,
            },
            {   name    => 'File::Temp',
                pattern => qr/\bFile::Temp\b/,
            },
        ],
    ) or diag 'Use tempdir() from Test::TempDir::Tiny instead.';

=head1 DESCRIPTION

Test::CodeAudit runs grep-style audits from an ordinary test file. Each
L</code_audit_ok> searches files for a pattern and records one result: a pass
when no file matches, or a failure listing each file that does, with the line
of its first match.

It doesn't parse Perl: a pattern matches in comments, POD and strings, and
after C<__END__> or C<__DATA__>.

=head1 FUNCTIONS

=head2 code_audit_ok

    code_audit_ok(
        name                => $test_name,
        paths               => $path | \@paths,
        exclude_paths       => \@paths,
        skip_named          => \@names,
        include_exts        => \@extensions,
        exclude_exts        => \@extensions,
        pattern             => qr/.../,
        unless_line_matches => qr/.../,
        unless_file_matches => qr/.../,
        rules               => \@rules,
        find_root           => $bool,
        root                => $dir,
    );

Exported by default. Records one test result, and returns true if no file
matched. C<find_root> and C<root> are described under L</RELATIVE PATHS>, and
defaults given with the import under L</DEFAULTS>.

=head3 name

The test name. Defaults to C<code_audit_ok: > and the rule names. Without its
C<name>, the second assertion in the L</SYNOPSIS> shows:

    ok 2 - code_audit_ok: Path::Tiny->tempdir or ->tempfile, File::Temp

=head3 paths

Required, in the call or as a default. A file or directory, or an array
reference of them, as strings or objects that stringify, such as
L<Path::Tiny>. Directories are searched recursively. Relative paths resolve
as L</RELATIVE PATHS> describes. An audit with no files to search passes.

A path named here is searched even if C<skip_named>, C<include_exts> or
C<exclude_exts> would skip it:

    paths        => [ 'lib', 'bin', 'Makefile.PL' ],
    include_exts => [qw(pm pl)],

The calling file is never searched: the file that called C<code_audit_ok>,
or a wrapper's caller if the wrapper raises C<$Test::Builder::Level>.

=head3 exclude_paths

An array reference of files or directories to skip, even if named in
C<paths>, however they are spelled or linked. For build output, use
L</skip_named>.

=head3 skip_named

An array reference of names to skip at any depth below a directory in
C<paths>, such as build output:

    skip_named => [qw(blib _build cover_db Makefile pm_to_blib MYMETA.json MYMETA.yml)],

Whole names, compared exactly: no paths, wildcards or C<qr//>. A name need
not exist.

Version-control directories, such as F<.git>, are skipped the same way
without being listed.

=head3 include_exts

An array reference of extensions, with or without the dot. Only files with
these are searched. C<''> means no extension, as for scripts:

    include_exts => [ qw(pm pl), '' ],

A dotfile such as F<.perltidyrc> has no extension.

=head3 exclude_exts

An array reference of extensions to skip, as for C<include_exts>. Binary
files are searched unless skipped:

    exclude_exts => [qw(zip tar gz png)],

=head3 pattern

A C<qr//> that no file may match, matched against a file's whole text,
decoded as L</READING FILES> describes. C</m> is added, so C<^> and C<$>
match at line boundaries. Give C<pattern>, L</rules>, or both; C<pattern> is
checked first.

=head3 unless_line_matches

A C<qr//> that excuses a match of C<pattern> whose first line also matches
it. Unmarked matches still fail:

    pattern             => qr/\bprint\s+STDERR\b/,
    unless_line_matches => qr/# audit-ok/,

It is combined with C<pattern> into one regex, so:

=over 4

=item *

C<\s>, C<\n> or C</s> can carry it onto the next line. Use C<[ \t]> for
C<\s>.

=item *

Its capturing groups shift numbered backreferences in C<pattern>. Use
C<\g{-1}> or named groups.

=back

=head3 unless_file_matches

A C<qr//> that excuses a file it matches from C<pattern>. For "has this but
lacks that":

    pattern             => qr/\b(?:croak|confess)\b/,
    unless_file_matches => qr/^use Carp\b/,

or for an opt-out comment that covers the file.

=head3 rules

An array reference of rules for one policy broken several ways, as in the
L</SYNOPSIS>. Each is a hash reference with a C<pattern>, and optionally
C<unless_line_matches>, C<unless_file_matches> and a C<name>, as above. A
file fails if it breaks any rule.

A rule without a C<name> is shown as its pattern. To keep a pattern, such as
one holding a password, out of the log, name it:

    rules => [ { name => 'no hardcoded password', pattern => qr/\Q$password\E/ } ],

=head1 RELATIVE PATHS

Relative paths in C<paths> and C<exclude_paths> resolve against the current
working directory.

Two arguments resolve them elsewhere:

=over 4

=item find_root

True to resolve against the repository's root, else the distribution's,
found above the calling file, so a test runs from any directory, such as from
inside F<xt/>. When the root it finds isn't the current working directory,
the first assertion notes it:

    # code_audit_ok: relative paths resolve against /home/me/My-Dist, the root found from .git

=item root

The directory to resolve against, absolute or relative to the current
working directory, such as a fixture tree:

    root  => "$FindBin::Bin/fixtures/repo",
    paths => [ 'lib', 'bin' ],

Failures list files relative to it.

=back

To turn on C<find_root> for every call, give it as a default, as
L</DEFAULTS> describes, or set the environment variable
C<TEST_CODEAUDIT_FIND_ROOT> to 1 for a whole test run.

=head1 DEFAULTS

The arguments that say what to search can be given once, with the import:

    use Test::CodeAudit code_audit_ok => { paths => [ 'lib', 'bin' ], find_root => 1 };

    code_audit_ok( name => 'no Dumper', pattern => qr/\bDumper\b/ );
    code_audit_ok( name => 'no TODO',   pattern => qr/\bTODO\b/, paths => 'lib' );

They are C<root>, C<find_root>, C<paths>, C<exclude_paths>, C<skip_named>,
C<include_exts> and C<exclude_exts>. A default acts as if given in the call,
and an argument in the call replaces it: the second audit searches only
F<lib>.

L<Exporter::Tiny>'s C<-as> imports more than one configuration:

    use Test::CodeAudit
        code_audit_ok => { -as => 'lib_audit_ok',   paths => [ 'lib', 'bin' ] },
        code_audit_ok => { -as => 'tests_audit_ok', paths => [ 't', 'xt' ] };

To share defaults between test files, export the configured function from a
module of your own. C<find_root> still searches above the test file that
calls it.

=head1 READING FILES

Files are decoded before matching: by their byte-order mark (UTF-8, UTF-16 or
UTF-32), else as UTF-8 if valid, else as Latin-1. A BOM stays as
C<\x{FEFF}>, and CRLF line endings stay, so C<$> doesn't match before
C<\r>. UTF-16 or UTF-32 without a BOM isn't recognized.

A file that can't be read makes the assertion die.

=head1 ENVIRONMENT

C<TEST_CODEAUDIT_FIND_ROOT> set to 1 turns on C<find_root> where neither the
call nor a default gives it, as L</RELATIVE PATHS> describes.

=head1 SEE ALSO

L<Perl::Critic> is the better tool for most rules, because it parses Perl
rather than searching text. To ban a module, use
L<Perl::Critic::Policy::Modules::ProhibitEvilModules>, which can say what to
use instead, and L<Test::Perl::Critic> to run it from your tests.

Reach for Test::CodeAudit when a rule matters now and finding or writing a
policy for it would take too long. A regular expression is less exact than a
parser, but it gets the rule in place in minutes.

L<Test::Fixme> runs one fixed audit: it fails on comments such as FIXME.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Test-CodeAudit/issues>.

=head1 SOURCE

L<https://github.com/tmhall/perl-Test-CodeAudit>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
