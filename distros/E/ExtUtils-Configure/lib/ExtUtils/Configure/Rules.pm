package ExtUtils::Configure::Rules;

use 5.008003;
use strict;
use warnings;

use ExtUtils::MM ();

our $VERSION = '0.03';

our (@HEADERS, @FRAGMENTS, $COMPILE, $PLAIN);

BEGIN {
    @HEADERS   = qw(include/*.h include/*/*.h include/*.c include/*/*.c *.h);
    @FRAGMENTS = qw(xs/*.xs xs/*.xsh xs/*.h);
    $COMPILE   = '$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.c';
    $PLAIN     = '$(CC) -c $(PASTHRU_INC) $(INC) $(CCCDLFLAGS) $(OPTIMIZE) $(PASTHRU_DEFINE) $(DEFINE)';
}

sub _list {
    my ($value) = @_;
    return () unless defined $value;
    return ref $value eq 'ARRAY' ? @$value : ref $value eq 'HASH' ? sort keys %$value : ($value);
}

sub _joined {
    return join ' ', grep { defined && length } @_;
}

sub globbed {
    my (@patterns) = @_;
    my (%seen, @files);
    for my $pattern (@patterns) {
        my @found = glob $pattern;
        push @files, grep { -f $_ && !$seen{$_}++ } @found;
    }
    return sort @files;
}

sub is_cl {
    my ($config) = @_;
    my $cc = defined $config->{cc} ? $config->{cc} : '';
    return $cc =~ /\bcl(?:\.exe)?\s*\z/i ? 1 : 0;
}

sub _objects {
    my ($given) = @_;
    my @objects;
    for my $pattern (_list($given)) {
        my $options = ref $given eq 'HASH' && ref $given->{$pattern} eq 'HASH' ? $given->{$pattern} : {};
        for my $source (globbed($pattern)) {
            (my $object = $source) =~ s/\.[^.\/]+\z//;
            push @objects, {
                source  => $source,
                object  => $object . '$(OBJ_EXT)',
                perl    => exists $options->{perl} ? ($options->{perl} ? 1 : 0) : 1,
                ccflags => defined $options->{ccflags} ? $options->{ccflags} : '',
            };
        }
    }
    return @objects;
}

sub plan {
    my (%given) = @_;
    my ($args, $own) = ($given{args}, $given{own} || {});
    my $base = (split /::/, $args->{NAME})[-1];

    my @header_globs = _list($own->{headers});
    @header_globs = @HEADERS unless @header_globs;
    my @fragment_globs = _list($own->{fragments});
    @fragment_globs = @FRAGMENTS unless @fragment_globs;
    my @object_globs = _list($own->{objects});

    my @headers   = globbed(@header_globs);
    my @fragments = globbed(@fragment_globs);
    my @objects   = _objects($own->{objects});

    my @top_xs = glob '*.xs';
    my @top_c  = glob '*.c';
    my $has_top = @top_xs || @top_c
        || (ref $args->{C} eq 'ARRAY' && @{ $args->{C} })
        || (ref $args->{XS} eq 'HASH' && %{ $args->{XS} })
        || $args->{XSMULTI} ? 1 : 0;

    my $given_object = ref $args->{OBJECT} eq 'ARRAY' ? "@{ $args->{OBJECT} }" : $args->{OBJECT};
    my %ours = map { $_->{object} => 1 } @objects;
    my @main = defined $given_object && length $given_object
        ? grep { !$ours{$_} } split ' ', $given_object
        : $has_top ? ('$(O_FILES)')
        :            ();

    my %case;
    for my $object ((map { $_->{object} } @objects), "$base\$(OBJ_EXT)", grep { !/\$\(O_FILES\)/ } @main) {
        my $key = lc $object;
        die "ExtUtils::Configure: the objects $case{$key} and $object differ only by case, "
          . "and are one file on a disk that does not tell case apart\n"
            if exists $case{$key} && $case{$key} ne $object;
        $case{$key} = $object;
    }

    my %depend;
    if (@fragments) {
        my @targets = ref $args->{XS} eq 'HASH' && %{ $args->{XS} } ? sort values %{ $args->{XS} }
                    : -f "$base.xs"                                  ? ("$base.c")
                    :                                                  ();
        $depend{$_} = '$(EUC_FRAGMENTS)' for @targets;
    }
    if (@headers) {
        $depend{$_} = '$(EUC_HEADERS)' for @main;
    }

    my $object_list;
    if (@objects) {
        my @all = defined $given_object && length $given_object ? split(' ', $given_object)
                : $has_top                                      ? ('$(BASEEXT)$(OBJ_EXT)')
                :                                                 ();
        my %listed = map { $_ => 1 } @all;
        push @all, grep { !$listed{$_}++ } map { $_->{object} } @objects;
        $object_list = "@all";
    }

    my %macro;
    $macro{EUC_HEADERS}   = "@headers"   if @headers;
    $macro{EUC_FRAGMENTS} = "@fragments" if @fragments;
    my $version_from = $args->{VERSION_FROM};
    my $stale = 0;
    if (defined $version_from && -f $version_from) {
        $macro{EUC_VERSION_FROM} = $version_from;
        $macro{EUC_VERSION}      = MM->parse_version($version_from);
        $stale = 1;
    }
    if ($given{compiled} || @headers || @fragments || @objects) {
        my %seen;
        $macro{EUC_GLOBS} = join ' ', grep { !$seen{$_}++ } @header_globs, @fragment_globs, @object_globs;
        $macro{EUC_FILES} = join ' ', @headers, @fragments, map { $_->{source} } @objects;
        $stale = 1;
    }

    return {
        base        => $base,
        headers     => \@headers,
        fragments   => \@fragments,
        objects     => \@objects,
        depend      => \%depend,
        macro       => \%macro,
        object_list => $object_list,
        clean       => [ map { $_->{object} } @objects ],
        stale       => $stale,
        cl          => is_cl($given{config} || {}),
        lib         => $given{lib},
    };
}

sub postamble {
    my ($mm, $plan) = @_;
    my $text = '';
    if (@{ $plan->{objects} }) {
        my ($compile) = $mm->c_o =~ /^\.c\$\(OBJ_EXT\)\s*:\s*\n\t([^\n]*\$\*\.c[^\n]*)$/m;
        $compile = $COMPILE unless defined $compile;
        my $needs = @{ $plan->{headers} } ? ' $(EUC_HEADERS)' : '';
        for my $one (@{ $plan->{objects} }) {
            my ($source, $object) = @$one{qw(source object)};
            my $into = $plan->{cl}             ? "-Fo$object"
                     : $mm->can('xs_obj_opt')  ? $mm->xs_obj_opt($object)
                     :                           "-o $object";
            my $command;
            if ($one->{perl}) {
                my $with = _joined($one->{ccflags}, $source);
                ($command = $compile) =~ s/\$\*\.c/$with/;
                $command =~ s/\s+\z//;
            }
            else {
                $command = _joined($PLAIN, $one->{ccflags}, $source);
            }
            $text .= "$object : $source$needs\n\t$command $into\n\n";
        }
    }
    if ($plan->{stale}) {
        my @switches = ((defined $plan->{lib} ? qq{"-I$plan->{lib}"} : ()), '-MExtUtils::Configure::Rules');
        my $check = $mm->oneliner('ExtUtils::Configure::Rules::fresh', \@switches);
        $text .= "config :: configure_fresh\n\t\$(NOECHO) \$(NOOP)\n\n"
               . "distdir : configure_fresh\n\n"
               . "configure_fresh :\n\t\$(NOECHO) $check \$(FIRST_MAKEFILE)\n\n";
    }
    return $text;
}

sub stale {
    my ($makefile) = @_;
    open my $fh, '<', $makefile or return ();
    my %macro;
    while (my $line = <$fh>) {
        $macro{$1} = $2 if $line =~ /^(EUC_[A-Z_]+)[ \t]*=[ \t]*(.*?)\s*$/;
    }
    close $fh;
    my @said;
    my $from = $macro{EUC_VERSION_FROM};
    if (defined $from && length $from) {
        my $was = defined $macro{EUC_VERSION} ? $macro{EUC_VERSION} : '';
        my $now = -f $from ? MM->parse_version($from) : 'gone';
        push @said, "$from is now $now and the Makefile was written for $was"
            if "$now" ne "$was";
    }
    if (defined $macro{EUC_GLOBS}) {
        my %was = map { $_ => 1 } split ' ', defined $macro{EUC_FILES} ? $macro{EUC_FILES} : '';
        my @now = globbed(split ' ', $macro{EUC_GLOBS});
        my %now = map { $_ => 1 } @now;
        push @said, map {"$_ is new since the Makefile was written"} grep { !$was{$_} } @now;
        push @said, map {"$_ is gone since the Makefile was written"} grep { !$now{$_} } sort keys %was;
    }
    return @said;
}

sub fresh {
    my ($makefile) = @_ ? @_ : @ARGV;
    my @said = stale($makefile);
    return 1 unless @said;
    print STDERR "ExtUtils::Configure: $_\n" for @said;
    print STDERR "ExtUtils::Configure: run perl Makefile.PL\n";
    exit 1;
}

sub recommends {
    my ($given, $merge) = @_;
    return $merge unless ref $given eq 'HASH' && %$given;
    my %phases = grep({ ref $given->{$_} ne 'HASH' } keys %$given) ? (runtime => $given) : %$given;
    my %meta = ref $merge eq 'HASH' ? %$merge : ();
    $meta{'meta-spec'} = { version => 2 } unless ref $meta{'meta-spec'} eq 'HASH';
    my %prereqs = ref $meta{prereqs} eq 'HASH' ? %{ $meta{prereqs} } : ();
    for my $phase (sort keys %phases) {
        next unless ref $phases{$phase} eq 'HASH' && %{ $phases{$phase} };
        my %one = ref $prereqs{$phase} eq 'HASH' ? %{ $prereqs{$phase} } : ();
        $one{recommends} = { %{ $one{recommends} || {} }, %{ $phases{$phase} } };
        $prereqs{$phase} = \%one;
    }
    $meta{prereqs} = \%prereqs;
    return \%meta;
}

1;

__END__

=head1 NAME

ExtUtils::Configure::Rules - the Makefile text of ExtUtils::Configure

=head1 SYNOPSIS

    use ExtUtils::Configure::Rules;

    my @said = ExtUtils::Configure::Rules::stale('Makefile');
    print "$_\n" for @said;

=head1 DESCRIPTION

Works out the dependency rules, the rules for C sources under a
subdirectory and the check that a Makefile still fits its distribution, for
L<ExtUtils::Configure>.

=head1 FUNCTIONS

=head2 plan

    my $plan = ExtUtils::Configure::Rules::plan(args => \%args, own => \%keys);

Reads the distribution in the current directory and returns what the
Makefile needs: C<headers>, C<fragments> and C<objects> as they were found,
C<depend> and C<macro> to add to the arguments, C<object_list> for
C<OBJECT>, and C<clean>.

=head2 postamble

    my $text = ExtUtils::Configure::Rules::postamble($makemaker, $plan);

The rules as Makefile text: one for each object under a subdirectory, and
the target that checks the Makefile.

=head2 stale

    my @said = ExtUtils::Configure::Rules::stale($makefile);

A sentence for each way the distribution no longer fits its Makefile: a
changed version, a file that is new, a file that is gone. Nothing where it
fits.

=head2 fresh

    ExtUtils::Configure::Rules::fresh($makefile);

Prints those sentences and exits with status 1, or returns true where there
are none. With no argument the Makefile's name is the first of C<@ARGV>,
which is how the Makefile calls it on every C<make>.

=head2 globbed

    my @files = ExtUtils::Configure::Rules::globbed('include/*.h', 'src/*.c');

The files those globs match, each once, in order.

=head2 recommends

    my $merged = ExtUtils::Configure::Rules::recommends(\%recommends, $meta_merge);

A C<META_MERGE> with the recommends written into it.

=head2 is_cl

True where a configuration's compiler is Microsoft's C<cl>.


=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
