package ExtUtils::Configure::Probe;

use 5.008003;
use strict;
use warnings;

use ExtUtils::Configure::Compiler ();

our $VERSION = '0.03';

our (%KEYS, %KINDS, %DEPTHS, %TARGETS, %NOT_INHERITED, @PREFIXES, $WIDTH);

BEGIN {
    %KINDS = (
        code     => 'link',
        header   => 'compile',
        function => 'link',
        member   => 'compile',
        flag     => 'compile',
        lib      => 'link',
        first    => '',
        sub      => '',
    );
    %KEYS = map { $_ => 1 } keys %KINDS, qw(
        name depth as try needs with cflags libs define absent to os off
        required yes no hint headers args prefixes
    );
    %DEPTHS        = map { $_ => 1 } qw(compile link run shared);
    %TARGETS       = map { $_ => 1 } qw(DEFINE CCFLAGS OPTIMIZE link);
    %NOT_INHERITED = map { $_ => 1 } qw(
        name first define absent required yes no hint os off needs with
    );
    @PREFIXES = ('/opt/homebrew/opt/%s', '/opt/homebrew', '/usr/local/opt/%s', '/usr/local',
        '/opt/local');
    $WIDTH = 24;
}

sub _list {
    my ($value) = @_;
    return () unless defined $value;
    return ref $value eq 'ARRAY' ? @$value : ($value);
}

sub _joined {
    return join ' ', grep { defined && length } @_;
}

sub _kinds {
    my ($probe) = @_;
    my @kinds = grep { exists $probe->{$_} } sort keys %KINDS;
    @kinds = grep { $_ ne q{code} } @kinds if exists $probe->{lib};
    return @kinds;
}

sub _fault {
    my ($label, $what) = @_;
    die "ExtUtils::Configure: $label: $what\n";
}

sub _check_one {
    my ($probe, $label, $inner) = @_;
    for my $key (sort keys %$probe) {
        _fault($label, "'$key' is not a key of a probe") unless $KEYS{$key};
    }
    my @kinds = _kinds($probe);
    _fault($label, q{it has no kind}) unless @kinds;
    _fault($label, "it has more than one kind: @kinds") if @kinds > 1;
    _fault($label, "'$probe->{depth}' is not a depth")
        if defined $probe->{depth} && !$DEPTHS{ $probe->{depth} };
    _fault($label, "'$probe->{as}' is not a way to build: c or perl")
        if defined $probe->{as} && $probe->{as} !~ /\A(?:c|perl)\z/;
    for my $target (_list($probe->{to})) {
        _fault($label, "'$target' is not a place a flag goes") unless $TARGETS{$target};
    }
    my ($kind) = @kinds;
    _fault($label, "'sub' is not a code reference")
        if $kind eq 'sub' && ref $probe->{sub} ne 'CODE';
    _fault($label, "'member' is not a struct and a member")
        if $kind eq 'member' && !(ref $probe->{member} eq 'ARRAY' && @{ $probe->{member} } == 2);
    if ($kind eq 'first') {
        _fault($label, "'first' is inside 'first'") if $inner;
        _fault($label, "'first' is not a list of probes")
            unless ref $probe->{first} eq 'ARRAY' && @{ $probe->{first} };
        my $count = 0;
        for my $choice (@{ $probe->{first} }) {
            $count++;
            _fault($label, "choice $count of 'first' is not a hash") unless ref $choice eq 'HASH';
            _check_one($choice, "$label, choice $count", 1);
        }
    }
    return;
}

sub check {
    my ($probes) = @_;
    my (%seen, $count);
    for my $probe (@$probes) {
        $count++;
        _fault("probe number $count", 'it is not a hash') unless ref $probe eq 'HASH';
        my $name = $probe->{name};
        _fault("probe number $count", 'it has no name') unless defined $name && length $name;
        my $label = "probe '$name'";
        _fault($label, 'the name is used twice') if $seen{$name};
        _check_one($probe, $label, 0);
        for my $key (qw(needs with)) {
            for my $other (_list($probe->{$key})) {
                _fault($label, "'$key' names '$other', which is not an earlier probe")
                    unless $seen{$other};
            }
        }
        $seen{$name} = 1;
    }
    return 1;
}

sub run {
    my ($probes, %given) = @_;
    check($probes);
    my $self = {
        compiler => $given{compiler} || ExtUtils::Configure::Compiler->new(log => $given{log}),
        os       => defined $given{os} ? $given{os} : $^O,
        env      => $given{env} || \%ENV,
        say      => $given{say} || sub { print @_ },
        answers  => $given{answers} || {},
    };
    my @order;
    for my $probe (@$probes) {
        $self->{compiler}->note("\n== probe $probe->{name} ==\n");
        my $answer = _answer($self, $probe);
        $self->{answers}{ $probe->{name} } = $answer;
        push @order, $answer;
        $self->{compiler}->note("answer: ", ($answer->{found} ? 'yes' : 'no'),
            " ($answer->{why})\n");
        _report($self, $probe, $answer);
        if ($probe->{required} && !$answer->{found}) {
            my $said = defined $probe->{no} ? $probe->{no} : "$probe->{name} was not found";
            $said .= "\n$probe->{hint}" if defined $probe->{hint};
            ExtUtils::Configure::stop("OS unsupported: $said");
        }
    }
    return { answers => $self->{answers}, order => \@order };
}

sub _os_matches {
    my ($self, $probe) = @_;
    my @wanted = _list($probe->{os});
    return 1 unless @wanted;
    my @not = map { substr $_, 1 } grep { /\A!/ } @wanted;
    my @is  = grep { !/\A!/ } @wanted;
    return 0 if grep { $_ eq $self->{os} } @not;
    return 1 unless @is;
    return scalar grep { $_ eq $self->{os} } @is;
}

sub _forced_off {
    my ($self, $probe) = @_;
    return $probe->{off} if defined $probe->{off} && $self->{env}{ $probe->{off} };
    my $without = $self->{env}{EXTUTILS_CONFIGURE_WITHOUT};
    return unless defined $without;
    return 'EXTUTILS_CONFIGURE_WITHOUT'
        if grep { $_ eq $probe->{name} } split /[\s,]+/, $without;
    return;
}

sub _answer {
    my ($self, $probe) = @_;
    my %answer = (
        name   => $probe->{name},
        found  => 0,
        why    => 'failed',
        rung   => '',
        cflags => '',
        libs   => '',
    );
    my ($unmet) = grep { !$self->{answers}{$_}{found} } _list($probe->{needs});
    if (!_os_matches($self, $probe)) {
        $answer{why} = 'os';
        return \%answer;
    }
    if (defined(my $switch = _forced_off($self, $probe))) {
        $answer{why} = 'off';
        $answer{off} = $switch;
    }
    elsif (defined $unmet) {
        $answer{why}   = 'needs';
        $answer{unmet} = $unmet;
    }
    else {
        my @from    = map { $self->{answers}{$_} } _list($probe->{needs}), _list($probe->{with});
        my $context = {
            cflags => _joined(map { $_->{cflags} } @from),
            libs   => _joined(map { $_->{libs} } @from),
        };
        my $got = _ask($self, $probe, $context, $probe->{name});
        %answer = (%answer, %$got);
        $answer{why} = $answer{found} ? 'ok' : 'failed';
    }
    if (!defined $answer{define}) {
        my $name = $answer{found} ? $probe->{define} : $probe->{absent};
        $answer{define} = $name if defined $name;
    }
    return \%answer;
}

sub _ask {
    my ($self, $probe, $context, $name) = @_;
    my ($kind) = _kinds($probe);
    my $ask = __PACKAGE__->can("_ask_$kind");
    return $ask->($self, $probe, $context, $name);
}

sub _build {
    my ($self, $probe, $name, $code, $depth, $cflags, $libs, $ldflags) = @_;
    my $compiler = $self->{compiler};
    my $as       = $probe->{as} || 'c';
    my $fresh    = $compiler->fresh_name($name);
    my $built
        = $depth eq 'compile' ? $compiler->compile($fresh, $code, cflags => $cflags, as => $as)
        : $depth eq 'link' ? $compiler->link($fresh, $code, cflags => $cflags, libs => $libs, as => $as)
        : $depth eq 'run'
        ? $compiler->run_program($fresh, $code, cflags => $cflags, libs => $libs, as => $as)
        : $compiler->shared($fresh, $code, cflags => $cflags, as => $as, ldflags => $ldflags);
    return $built->{ok} ? 1 : 0;
}

sub _split_rung {
    my ($rung) = @_;
    my (@cflags, @libs);
    for my $word (split ' ', defined $rung ? $rung : '') {
        if ($word =~ /\A-[lL]/ || $word =~ /\.(?:a|lib|so|dylib)\z/) {
            push @libs, $word;
        }
        else {
            push @cflags, $word;
        }
    }
    return (_joined(@cflags), _joined(@libs));
}

sub _ladder {
    my ($self, $probe, $context, $name, $code, $default) = @_;
    my $depth = $probe->{depth} || $default;
    my @rungs = _list($probe->{try});
    @rungs = ('') unless @rungs;
    for my $rung (@rungs) {
        my ($rung_cflags, $rung_libs) = _split_rung($rung);
        my $cflags = _joined($context->{cflags}, $probe->{cflags}, $rung_cflags);
        my $libs   = _joined($probe->{libs}, $rung_libs, $context->{libs});
        next unless _build($self, $probe, $name, $code, $depth, $cflags, $libs);
        return {
            found  => 1,
            rung   => defined $rung ? $rung : '',
            cflags => _joined($probe->{cflags}, $rung_cflags),
            libs   => _joined($probe->{libs}, $rung_libs),
        };
    }
    return { found => 0 };
}

sub _includes {
    my (@headers) = @_;
    return join '', map {"#include <$_>\n"} @headers;
}

sub _ask_code {
    my ($self, $probe, $context, $name) = @_;
    return _ladder($self, $probe, $context, $name, $probe->{code}, $KINDS{code});
}

sub _ask_header {
    my ($self, $probe, $context, $name) = @_;
    my $code = _includes(_list($probe->{header})) . $ExtUtils::Configure::Compiler::EMPTY;
    return _ladder($self, $probe, $context, $name, $code, $KINDS{header});
}

sub _ask_function {
    my ($self, $probe, $context, $name) = @_;
    my $function = $probe->{function};
    my $code     = _includes(_list($probe->{headers}));
    if (defined $probe->{args}) {
        $code .= "int main(void) { (void)$function($probe->{args}); return 0; }\n";
    }
    else {
        $code .= "typedef void (*euc_function)(void);\n"
               . "static euc_function volatile euc_address = (euc_function)$function;\n"
               . "int main(void) { return euc_address == 0; }\n";
    }
    return _ladder($self, $probe, $context, $name, $code, $KINDS{function});
}

sub _ask_member {
    my ($self, $probe, $context, $name) = @_;
    my ($struct, $member) = @{ $probe->{member} };
    my $code = _includes(_list($probe->{headers}))
             . "static $struct euc_struct;\n"
             . "int main(void) { return sizeof(euc_struct.$member) ? 0 : 1; }\n";
    return _ladder($self, $probe, $context, $name, $code, $KINDS{member});
}

sub _ask_flag {
    my ($self, $probe, $context, $name) = @_;
    my $flag  = $probe->{flag};
    my $depth = $probe->{depth} || $KINDS{flag};
    my @to    = _list($probe->{to});
    @to = ('CCFLAGS') unless @to;
    return { found => 0 } if $self->{compiler}->is_cl && $flag =~ /\A-[fmW]/;
    return { found => 0 } if $depth eq 'shared' && $self->{os} =~ /\A(?:MSWin32|cygwin)\z/;
    my $cflags = _joined($context->{cflags}, $probe->{cflags}, '-Werror', $flag);
    my $onlink = (grep { $_ eq 'link' } @to) ? $flag : '';
    my $ok     = _build($self, $probe, $name, $ExtUtils::Configure::Compiler::EMPTY,
        $depth, $cflags, _joined($probe->{libs}, $context->{libs}), $onlink);
    return { found => 0 } unless $ok;
    return { found => 1, flag => $flag, to => \@to };
}

sub _pkg_config {
    my ($self, $names) = @_;
    my $compiler = $self->{compiler};
    my $command  = $self->{env}{PKG_CONFIG} || 'pkg-config';
    my ($status) = $compiler->run("$command --exists $names");
    return unless $status == 0;
    my @got;
    for my $ask (qw(--cflags --libs)) {
        my ($failed, $said) = $compiler->run("$command $ask $names");
        $said = '' if $failed || !defined $said;
        $said =~ s/\s+/ /g;
        $said =~ s/\A | \z//g;
        push @got, $said;
    }
    return @got;
}

sub _ask_lib {
    my ($self, $probe, $context, $name) = @_;
    my @names = map { split ' ' } _list($probe->{lib});
    my $bare  = $probe->{libs};
    my $depth = $probe->{depth} || $KINDS{lib};
    my $code  = defined $probe->{code} ? $probe->{code} : $ExtUtils::Configure::Compiler::EMPTY;
    my @places;
    if (my ($cflags, $libs) = _pkg_config($self, "@names")) {
        $libs = $bare if !length $libs && defined $bare;
        push @places, [ 'pkg-config', $cflags, $libs ];
    }
    if (defined $bare) {
        push @places, [ 'bare', '', $bare ];
        my @prefixes = defined $probe->{prefixes} ? _list($probe->{prefixes}) : @PREFIXES;
        my %seen;
        for my $pattern (@prefixes) {
            for my $prefix ($pattern =~ /%s/ ? map { sprintf $pattern, $_ } @names : $pattern) {
                next if $seen{$prefix}++ || !-d "$prefix/include";
                push @places, [ $prefix, qq{-I$prefix/include}, qq{-L$prefix/lib $bare} ];
            }
        }
    }
    for my $place (@places) {
        my ($where, $cflags, $libs) = @$place;
        next unless _build($self, $probe, $name, $code, $depth,
            _joined($context->{cflags}, $probe->{cflags}, $cflags),
            _joined($libs, $context->{libs}));
        return {
            found  => 1,
            place  => $where,
            cflags => _joined($probe->{cflags}, $cflags),
            libs   => $libs,
        };
    }
    return { found => 0 };
}

sub _ask_first {
    my ($self, $probe, $context, $name) = @_;
    my %inherited = map { $_ => $probe->{$_} } grep { !$NOT_INHERITED{$_} } keys %$probe;
    my $count = 0;
    for my $choice (@{ $probe->{first} }) {
        $count++;
        my %one = (%inherited, %$choice);
        my $got = _ask($self, \%one, $context, "${name}_$count");
        next unless $got->{found};
        $got->{define} = $choice->{define} if defined $choice->{define};
        $got->{choice} = $count;
        return $got;
    }
    return { found => 0 };
}

sub _ask_sub {
    my ($self, $probe) = @_;
    my $got = $probe->{sub}->({ %{ $self->{answers} } });
    return { found => 1, %$got } if ref $got eq 'HASH';
    return { found => $got ? 1 : 0 };
}

sub _report {
    my ($self, $probe, $answer) = @_;
    return if $answer->{why} eq 'os';
    my $name   = $probe->{name};
    my $dots   = '.' x ($WIDTH > length $name ? $WIDTH - length $name : 3);
    my $detail = '';
    if ($answer->{found}) {
        my $how = defined $answer->{place} ? $answer->{place} : $answer->{rung};
        $detail = " ($how)" if defined $how && length $how;
    }
    elsif ($answer->{why} eq 'off') {
        $detail = " (off: $answer->{off})";
    }
    elsif ($answer->{why} eq 'needs') {
        $detail = " (needs $answer->{unmet})";
    }
    my $say = $self->{say};
    $say->("probe $name $dots ", ($answer->{found} ? 'yes' : 'no'), "$detail\n");
    my $sentence = $answer->{found} ? $probe->{yes} : $probe->{no};
    $say->("  $sentence\n") if defined $sentence;
    $say->("  $probe->{hint}\n") if !$answer->{found} && defined $probe->{hint};
    return;
}

1;

__END__

=head1 NAME

ExtUtils::Configure::Probe - the probes of ExtUtils::Configure

=head1 SYNOPSIS

    use ExtUtils::Configure;
    use ExtUtils::Configure::Probe;

    my $got = ExtUtils::Configure::Probe::run([
        { name => 'stdint', header => 'stdint.h' },
        { name => 'maths', function => 'cos', headers => ['math.h'], try => [ '', '-lm' ] },
    ]);

    print "cos needs $got->{answers}{maths}{rung}\n" if $got->{answers}{maths}{found};

=head1 DESCRIPTION

Asks the machine a list of questions and returns the answers. This is what
runs the C<probes> of L<ExtUtils::Configure/PROBES>, where the keys of a
probe are set out.

=head1 FUNCTIONS

=head2 run

    my $got = ExtUtils::Configure::Probe::run(\@probes, %options);

Checks the probes, asks each in order and prints a line for each.
C<< $got->{answers} >> is a hash of name to answer and C<< $got->{order} >>
is the answers as a list.

C<compiler> is an L<ExtUtils::Configure::Compiler> to build with. C<log> is
a file for one made here. C<os> is a system name in place of C<$^O>. C<env>
is a hash in place of C<%ENV>. C<say> is a code reference called with what
would be printed. C<answers> is a hash to add the answers to.

=head2 check

    ExtUtils::Configure::Probe::check(\@probes);

Dies with a sentence that names the probe where one has no name, a name used
before, no kind, more than one kind, a key or a depth that is not known, or a
C<needs> or C<with> that names a probe that is not earlier in the list.


=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
