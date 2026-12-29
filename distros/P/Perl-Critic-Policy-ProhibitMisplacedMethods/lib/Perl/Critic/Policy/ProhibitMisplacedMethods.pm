package Perl::Critic::Policy::ProhibitMisplacedMethods 0.004;

# ABSTRACT: A method goes in the class whose subclasses all need it, no higher and no lower.

use 5.014;

use strict;
use warnings FATAL => 'all';

use re '/aa';

# A read of $index->{a}{b} does not create $index->{a}.
no autovivification;

use Readonly;

use List::Util   ();
use Scalar::Util ();

use Perl::Critic::Distribution ();
use Perl::Critic::Utils        qw{ :severities :classification };
use parent                     qw{Perl::Critic::Policy};


Readonly::Hash my %EXPL_FOR => (
    down => q{Move it into the subclass that uses it, so that no other subclass inherits it},
    up   => q{Move it into the class that they inherit from, so that they share one copy},
);

Readonly::Hash my %DESC_FOR => (
    down => q{Sub %s is used only by %s, a subclass of %s},
    up   => q{Sub %s is also defined in %s, under %s, which does not define it},
);

Readonly::Scalar my $DEFAULT_ALLOW_SUBS => join ' ', Perl::Critic::Distribution->called_by_perl();

# The parts of a distribution that are read, and checked.  A subclass or a
# call in a test is the business of the test.
Readonly::Hash my %CODE_AREA => ( bin => 1, lib => 1 );

Readonly::Array my @INTERPOLATING => qw{
  PPI::Token::Quote::Double
  PPI::Token::Quote::Interpolate
  PPI::Token::QuoteLike::Backtick
  PPI::Token::QuoteLike::Command
  PPI::Token::QuoteLike::Regexp
  PPI::Token::Regexp
  PPI::Token::HereDoc
};

# The words before sub that make it a lexical sub, which is not a method.
Readonly::Hash my %LEXICAL => ( my => 1, state => 1 );

Readonly::Scalar my $INTERPOLATED_CALL_RX => qr/ -> \s* (?: \w+ :: )* (\w+) /xs;
Readonly::Scalar my $NAME_RX              => qr/ \A \w+ \z /xs;
Readonly::Scalar my $PACKAGE_RX           => qr/ \A [[:alpha:]_] \w* (?: :: \w+ )* \z /xs;

# One index per distribution root, for the life of the process, as
# ProhibitUnusedDefinitions keeps.  our, so that a test can empty it.
our %INDEX_FOR;

# Change it when what collect returns changes shape.
Readonly::Scalar my $DATA_FORMAT => 3;

# The record of a package in what walk found, made on first mention.
my $package = sub {
    my ( $found, $pkg ) = @_;
    return $found->{packages}{$pkg} //= { parents => [], roles => [], requires => [], subs => {} };
};

# Whether $stmt is a call of the function $word, as with and requires are.
my $call_of = sub {
    my ( $stmt, $word ) = @_;
    return if $stmt->isa('PPI::Statement::Include');
    my $first = $stmt->schild(0);
    return $first && $first->isa('PPI::Token::Word') && $first->content() eq $word;
};

# Whether the first of $chain gets $name from elsewhere: a class above it, or
# a role that it or a class above it assumes.
my $inherits = sub {
    my ( $index, $chain, $name ) = @_;
    return ( List::Util::any { $index->{defines}{$_}{$name} } @{$chain}[ 1 .. $#$chain ] )
      || ( List::Util::any { named_by_role( $index, $_, $name ) } @$chain );
};


sub supported_parameters {
    return (
        {
            name           => 'allow_subs',
            description    => 'Subs that are never reported, in addition to the built-in list.',
            default_string => $DEFAULT_ALLOW_SUBS,
            behavior       => 'string list',
        },
        Perl::Critic::Distribution->policy_parameters(),
    );
}


sub initialize_if_enabled {
    my ( $self, $config ) = @_;

    # 'string list' hands us the configured value in place of the default.
    $self->{_allow_subs}{$_} = 1 for split m/\s+/xs, $DEFAULT_ALLOW_SUBS;

    # Through a closure, so that a test that replaces collect is seen.
    Perl::Critic::Distribution->register(
        name    => __PACKAGE__,
        version => join( q{/}, $DATA_FORMAT, Perl::Critic::Distribution->stamp(__FILE__) // q{} ),
        collect => sub { return collect(@_) },
    );

    return $self->SUPER::initialize_if_enabled($config);
}


sub default_severity { return $SEVERITY_LOW }


sub default_themes { return qw(maintenance) }


sub applies_to { return qw(PPI::Statement::Sub) }


sub violates {
    my ( $self, $elem, $doc ) = @_;

    my $subs = $self->subs_in($doc)    or return;
    my $def  = _def_at( $subs, $elem ) or return;
    my ( $pkg, $name ) = @$def;
    return if $self->{_allow_subs}{$name} || $self->{_allow_subs}{"${pkg}::$name"};

    my $index = $INDEX_FOR{ $subs->{dist}->root() } //= index_of( $subs->{dist} );

    my @found;
    if ( my $below = used_only_below( $index, $pkg, $name ) ) {
        push @found, $self->violation( sprintf( $DESC_FOR{down}, "${pkg}::$name", $below, $pkg ), $EXPL_FOR{down}, $elem );
    }
    if ( my ( $above, @others ) = defined_beside( $index, $pkg, $name ) ) {
        my $others = @others > 1 ? join( ', ', @others[ 0 .. $#others - 1 ] ) . " and $others[-1]" : $others[0];
        push @found, $self->violation( sprintf( $DESC_FOR{up}, "${pkg}::$name", $others, $above ), $EXPL_FOR{up}, $elem );
    }
    return @found;
}


sub subs_in {
    my ( $self, $doc ) = @_;

    my $last = $self->{_last};
    return $last->{subs} if $last && Scalar::Util::refaddr( $last->{doc} ) == Scalar::Util::refaddr($doc);

    my $subs;
    my $file = $doc->filename();
    my ( undef, $area ) = Perl::Critic::Distribution->root_of($file);
    if ( $area && $CODE_AREA{$area} ) {

        my $dist      = Perl::Critic::Distribution->for_file( $file, cache => $self->{_cache}, cache_dir => $self->{_cache_dir} );
        my $collected = $dist && $dist->collected_from( __PACKAGE__, $doc );
        if ($collected) {
            my %by_location;
            foreach my $def ( @{ $collected->{defs} } ) {
                my ( $pkg, $name, $line, $column ) = @$def;
                $by_location{"$line:$column"} = [ $pkg, $name ];
            }
            $subs = { dist => $dist, by_location => \%by_location };
        }
        elsif ($dist) {
            my %by_elem;
            foreach my $def ( @{ walk( $doc->ppi_document() )->{defs} } ) {
                $by_elem{ Scalar::Util::refaddr( $def->[0] ) } = [ @{$def}[ 1, 2 ] ];
            }
            $subs = { dist => $dist, by_elem => \%by_elem };
        }
    }

    # The document is held, not just its address, so the address cannot be
    # handed to the next document while we still think we know what is in it.
    $self->{_last} = { doc => $doc, subs => $subs };
    return $subs;
}

# The package and the name of the sub that the statement $elem defines.
sub _def_at {
    my ( $subs, $elem ) = @_;
    return $subs->{by_elem}{ Scalar::Util::refaddr($elem) } if $subs->{by_elem};
    my $location = $elem->location() or return;
    return $subs->{by_location}{"$location->[0]:$location->[1]"};
}


sub index_of {
    my ($dist) = @_;

    my $by_file = $dist->collected(__PACKAGE__);
    my ( %declared, %parents, %roles, %requires, %defines, %users );
    foreach my $file ( sort keys %$by_file ) {
        next if !$CODE_AREA{ $dist->area_of($file) // q{} };

        my $found = $by_file->{$file};
        foreach my $pkg ( keys %{ $found->{packages} } ) {
            my $record = $found->{packages}{$pkg};
            $declared{$pkg} = 1;
            push @{ $parents{$pkg} }, @{ $record->{parents} };
            push @{ $roles{$pkg} },   @{ $record->{roles} };
            $requires{$pkg}{$_} = 1 for @{ $record->{requires} };
            $defines{$pkg}{$_}  = 1 for @{ $record->{subs} };
        }
        foreach my $use ( @{ $found->{uses} } ) {
            my ( $pkg, $in_sub, $name ) = @$use;
            $users{$name}{$pkg}{$in_sub} = 1;
        }
    }

    foreach my $pkg ( keys %parents ) {
        my %seen;
        $parents{$pkg} = [ grep { !$seen{$_}++ } @{ $parents{$pkg} } ];
    }
    return { declared => \%declared, parents => \%parents, roles => \%roles, requires => \%requires, defines => \%defines, users => \%users };
}


sub named_by_role {
    my ( $index, $pkg, $name ) = @_;

    my @roles = @{ $index->{roles}{$pkg} // [] };
    my %seen;
    while ( defined( my $role = shift @roles ) ) {
        next     if $seen{$role}++;
        return 1 if !$index->{declared}{$role} || $index->{requires}{$role}{$name} || $index->{defines}{$role}{$name};
        push @roles, @{ $index->{roles}{$role} // [] };
    }
    return 0;
}


sub ancestry {
    my ( $index, $pkg ) = @_;

    my @chain = ($pkg);
    my %seen  = ( $pkg => 1 );
    my @parents;
    while ( @parents = @{ $index->{parents}{ $chain[-1] } // [] } ) {
        return                if @parents > 1 || $seen{ $parents[0] }++;
        return ( \@chain, 1 ) if !$index->{parents}{ $parents[0] };
        push @chain, $parents[0];
    }
    return ( \@chain, 0 );
}


sub used_only_below {
    my ( $index, $pkg, $name ) = @_;

    my $users = $index->{users}{$name} // {};
    my %user;
    foreach my $user ( keys %$users ) {

        # A use inside the sub itself is recursion, and not a user.
        my @in = grep { $user ne $pkg || $_ ne "${pkg}::$name" } keys %{ $users->{$user} };
        $user{$user} = 1 if @in;
    }
    $user{$_} = 1 for grep { $_ ne $pkg && $index->{defines}{$_}{$name} } keys %{ $index->{defines} };
    return if !%user;

    # The path from the class below $pkg down to each user, and what they share.
    my $shared;
    foreach my $user ( sort keys %user ) {
        my ($chain) = ancestry( $index, $user ) or return;
        my ($at)    = grep { $chain->[$_] eq $pkg } 0 .. $#$chain;
        return if !defined $at;
        my @down = reverse @{$chain}[ 0 .. $at - 1 ];
        $shared //= \@down;
        my $common = 0;
        $common++ while $common < @$shared && $common < @down && $shared->[$common] eq $down[$common];
        $shared = [ @{$shared}[ 0 .. $common - 1 ] ];
    }
    return @$shared ? $shared->[-1] : undef;
}


sub defined_beside {
    my ( $index, $pkg, $name ) = @_;

    my ( $mine, $outside ) = ancestry( $index, $pkg );
    return if !$mine || $outside || $inherits->( $index, $mine, $name );

    my %above = map { $mine->[$_] => $_ } 1 .. $#$mine;
    my ( $nearest, @beside );
    foreach my $other ( sort grep { $_ ne $pkg && $index->{defines}{$_}{$name} } keys %{ $index->{defines} } ) {
        my ( $theirs, $out ) = ancestry( $index, $other );
        next if !$theirs || $out || $inherits->( $index, $theirs, $name );

        my ($shared) = grep { exists $above{$_} } @{$theirs}[ 1 .. $#$theirs ];
        next if !defined $shared;
        if ( !defined $nearest || $above{$shared} < $above{$nearest} ) {
            ( $nearest, @beside ) = ( $shared, $other );
        }
        elsif ( $shared eq $nearest ) {
            push @beside, $other;
        }
    }
    return defined $nearest ? ( $nearest, @beside ) : ();
}


sub collect {
    my ($ppi) = @_;

    my $found = walk($ppi);
    my %packages;
    foreach my $pkg ( keys %{ $found->{packages} } ) {
        my $declared = $found->{packages}{$pkg};
        $packages{$pkg} = {
            parents  => $declared->{parents},
            roles    => $declared->{roles},
            requires => $declared->{requires},
            subs     => [ sort keys %{ $declared->{subs} } ],
        };
    }
    my @defs;
    foreach my $def ( @{ $found->{defs} } ) {
        my ( $statement, $pkg, $name ) = @$def;
        push @defs, [ $pkg, $name, @{ $statement->location() }[ 0, 1 ] ];
    }
    return { packages => \%packages, uses => [ map { [ split m/\0/xs, $_, 3 ] } sort keys %{ $found->{uses} } ], defs => \@defs };
}


sub walk {
    my ($ppi) = @_;

    my %found = ( defs => [], packages => {}, uses => {} );
    Perl::Critic::Distribution->walk(
        $ppi,
        sub {
            my ( $child, $pkg, $in_sub ) = @_;

            if ( $child->isa('PPI::Statement::Package') ) {
                $package->( \%found, $child->namespace() );
                return;
            }

            my $first = $child->isa('PPI::Statement') ? $child->schild(0) : undef;
            if ( $child->isa('PPI::Statement::Sub') && !$child->forward() && !( $first && $LEXICAL{ $first->content() } ) ) {
                my ( $owner, $name ) = $child->name() =~ m/\A(?:(.+)::)?(\w+)\z/xs;
                $owner //= $pkg;
                $package->( \%found, $owner )->{subs}{$name} = 1;
                push @{ $found{defs} }, [ $child, $owner, $name ];
                return;
            }

            # A class names its parents and its roles, and a role what it
            # requires, outside its subs.
            if ( $child->isa('PPI::Statement') && !defined $in_sub ) {
                my $record = $package->( \%found, $pkg );
                push @{ $record->{parents} },  parents_named($child);
                push @{ $record->{roles} },    roles_named($child);
                push @{ $record->{requires} }, requirements_named($child);
            }

            $found{uses}{ join "\0", $pkg, $in_sub // q{}, $_ } = 1 for $child->isa('PPI::Node') ? () : names_used($child);
            return;
        },
    );
    return \%found;
}


sub parents_named {
    my ($stmt) = @_;

    my $first = $stmt->schild(0) or return;
    my $names;
    if ( $stmt->isa('PPI::Statement::Include') ) {
        my $module = $stmt->module() // q{};
        $names = $stmt->type() eq 'use' && ( $module eq 'parent' || $module eq 'base' );
    }
    elsif ( $first->isa('PPI::Token::Word') && $first->content() eq 'extends' ) {
        $names = 1;
    }
    elsif ( $stmt->find_first( sub { $_[1]->isa('PPI::Token::Symbol') && $_[1]->symbol() =~ m/\A\@(?:\w+::)*ISA\z/xs } ) ) {
        $names = $first->content() eq 'push' || $stmt->find_first( sub { $_[1]->isa('PPI::Token::Operator') && $_[1]->content() eq q{=} } );
    }
    return if !$names;

    return grep { m/$PACKAGE_RX/xs } quoted_words($stmt);
}


sub roles_named {
    my ($stmt) = @_;
    return if !$call_of->( $stmt, 'with' );
    return grep { m/$PACKAGE_RX/xs } quoted_words($stmt);
}


sub requirements_named {
    my ($stmt) = @_;
    return if !$call_of->( $stmt, 'requires' );
    return grep { m/$NAME_RX/xs } quoted_words($stmt);
}


sub quoted_words {
    my ($stmt) = @_;

    my @words;
    foreach my $words ( @{ $stmt->find('PPI::Token::QuoteLike::Words') || [] } ) {
        push @words, $words->literal();
    }
    foreach my $quote ( @{ $stmt->find('PPI::Token::Quote') || [] } ) {
        push @words, $quote->string();
    }
    return @words;
}


sub names_used {
    my ($token) = @_;

    my @names;
    if ( $token->isa('PPI::Token::Word') ) {
        my $call =
             !$token->parent()->isa('PPI::Statement::Sub')
          && !is_package_declaration($token)
          && !is_included_module_name($token)
          && ( is_method_call($token) || is_function_call($token) );
        push @names, $token->content() =~ m/(\w+)\z/xs if $call;
    }
    elsif ( $token->isa('PPI::Token::Symbol') ) {
        push @names, $token->symbol() =~ m/\A&(?:\w+::)*(\w+)\z/xs;
    }
    elsif ( $token->isa('PPI::Token::QuoteLike::Words') ) {
        push @names, grep { m/$NAME_RX/xs } $token->literal();
    }
    elsif ( $token->isa('PPI::Token::Quote') ) {
        push @names, grep { m/$NAME_RX/xs } $token->string();
    }

    if ( List::Util::any { $token->isa($_) } @INTERPOLATING ) {
        my $content = $token->isa('PPI::Token::HereDoc') ? join( q{}, $token->heredoc() ) : $token->content();
        push @names, $content =~ m/$INTERPOLATED_CALL_RX/gxs;
    }
    return @names;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Policy::ProhibitMisplacedMethods - A method goes in the class whose subclasses all need it, no higher and no lower.

=head1 VERSION

version 0.004

=head1 Perl::Critic::Policy::ProhibitMisplacedMethods

A class hierarchy works when each method is in the class whose subclasses all
need it.  A method that only one subclass needs, in the class above it, is
inherited by every other subclass for nothing.  Two subclasses that each define
the same method, under a class that defines none, are two copies of one thing,
and the next subclass makes a third.

Where a method is used is not a question that one file can answer.  So this
policy reads the whole distribution around the file that it critiques, through
L<Perl::Critic::Distribution>.  Another policy that reads the distribution
through the same library shares the parse.

It reports two things, each at the definition of the sub that is misplaced.

=over 4

=item A sub that only one subclass uses

A sub of a class, when everything in F<bin/> and F<lib/> that uses it is one
subclass, or that subclass and the classes below it.  Move it down into that
subclass.

=item A sub that two subclasses define, and the class above them does not

A sub of a class, when another class of the distribution defines a sub of the
same name, and the nearest class that both inherit from defines none, and
neither does any class above that one.  Move it up into that class.

=back

=head2 PROHIBITED

    package My::Base;
    sub helper { ... }                       # only My::Base::One uses it

    package My::Base::One;
    use parent -norequire, 'My::Base';
    sub run { my ($self) = @_; return $self->helper }

    package My::Base::Two;
    use parent -norequire, 'My::Base';
    sub release_command { ... }              # My::Base::Three has one too,
                                             # and My::Base has none

    package My::Base::Three;
    use parent -norequire, 'My::Base';
    sub release_command { ... }

=head2 ALLOWED

    package My::Base;
    sub hook { return () }                   # a default that a subclass can override
    sub run  { my ($self) = @_; return $self->hook }

    package My::Base::One;
    use parent -norequire, 'My::Base';
    sub hook { return 'one' }

A sub that the class itself uses, or that anything outside its subclasses uses,
is an interface.  It stays where it is, however few subclasses override it.

=head2 WHAT COUNTS AS A USE

Every use is matched by its name alone, because the class behind C<$obj> is not
known statically.  So this policy counts more uses than there are, and that
makes it report less, never more.

=over 4

=item * A method call, C<< $obj->helper >>, C<< $self->SUPER::helper >> or
C<< Some::Class->helper >>, and a method call inside an interpolating string,
as C<< "@{[ $obj->helper ]}" >>.

=item * A function call, bare or qualified: C<helper()>, C<My::Base::helper()>.

=item * A reference: C<\&helper>.

=item * A string or a C<qw{}> word that spells the name, as in
C<< $self->can('helper') >> or a dispatch table of names.

=item * A definition of the same name in a subclass, which overrides it.

=back

A use counts only from a file in F<bin/> or F<lib/>.  A call from a test does
not make a subclass need a sub.  A use inside the sub itself, which is
recursion, does not count.

A sub that nothing uses is not reported.  That is
L<Perl::Critic::Policy::ProhibitUnusedDefinitions>.

=head2 PARENTS

A class names its parents in one of these ways:

    use parent qw{My::Base};
    use parent -norequire, 'My::Base';
    use base 'My::Base';
    our @ISA = ('My::Base');
    push @ISA, 'My::Base';
    extends 'My::Base';                      # Moose, Moo and Mouse

=head2 ROLES

A class names the roles that it assumes with C<with>, as Moose, Moo, Mouse and
L<Role::Tiny::With> spell it, and a role names the subs that its class must
define with C<requires>:

    package My::Role;
    use Role::Tiny;
    requires qw{release_command};

    package My::Base::Two;
    use parent -norequire, 'My::Base';
    use Role::Tiny::With;
    with 'My::Role';
    sub release_command { ... }

A sub that a role requires, or defines as a default, belongs in each class that
assumes the role.  So a definition of it in such a class is not reported as
another copy of a definition in a class beside it.  The same is true when the
class assumes the role through another role, or through a class above it.  It
is also true for a role outside the distribution, because this policy cannot
read what that role requires.

=head2 CAVEATS

A class with more than one parent, or below one, is never reported, because
the class to move a sub to is not a single class.

A sub is reported as defined twice only when every class above both
definitions is in the distribution.  A class above them in another
distribution can define the sub, and this policy reads only this one.

A subclass in another distribution can use a sub of this one, and so can a
template.  Neither is read.  So a sub that a plugin outside the distribution
uses, and that one subclass in it uses, is reported.  That is what
C<allow_subs> and C<## no critic> are for.

A role that calls a sub of a class is a use from outside the subclasses of that
class, also when only one subclass assumes the role.

A method name built at runtime, as in C<< $obj->$name >>, is not read.  The
string that holds the name usually is, as a string.

The distribution is read once per process.  A file edited after that is not
seen again in that process.  L<Perl::Critic::Distribution/THE CACHE ON DISK>
is how the next process sees it.

=head2 CONFIGURATION

=over 4

=item C<allow_subs>

Space separated subs that are never reported, as a bare name or qualified with
its package.  Adds to the built-in list, which is the names that perl or a
framework calls for you, such as C<DESTROY>, C<import> and C<BUILD>:

    [ProhibitMisplacedMethods]
    allow_subs = new My::Base::release_command

=item C<cache>

Whether to keep what was read on disk between runs.  On by default.

=item C<cache_dir>

Where it is kept.  The default is that of L<Perl::Critic::Distribution>.  Give
every policy that reads the distribution the same one, or none, so that they
share a parse.

=back

=head2 METHODS

=head3 supported_parameters

C<allow_subs>, the names that are never reported, added to the built-in list.
C<cache> and C<cache_dir>, as L<Perl::Critic::Distribution> keeps them.

Returns a list of HashRef, one for each parameter.

    my @parameters = $policy->supported_parameters();

=head3 initialize_if_enabled

Folds the built-in exemptions back into whatever was configured, and registers
C<collect> with L<Perl::Critic::Distribution>, so that it runs in the same
parse as what any other enabled policy needs.

Returns Bool, what L<Perl::Critic::Policy> returns: true to keep the policy.

    my $enabled = $policy->initialize_if_enabled($config);

=head3 default_severity

Low: the sub works where it is, and is only harder to find.

Returns Int, the severity.

    my $severity = $policy->default_severity();

=head3 default_themes

C<maintenance>.

Returns a list of Str, the themes.

    my @themes = $policy->default_themes();

=head3 applies_to

A sub statement, which is what the policy judges.

Returns a list of Str, the classes of PPI element that L</violates> gets.

    my @classes = $policy->applies_to();

=head3 violates

A violation for a sub that only one subclass uses, and one for a sub that
another class defines where the class above both does not.

Returns a list of Perl::Critic::Violation objects, which is empty when the sub
is where it belongs.

    my @violations = $policy->violates( $elem, $doc );

=head3 subs_in

    my $subs = $policy->subs_in($doc);

The distribution of a L<Perl::Critic::Document>, and the package and the name
of each sub that it defines:
C<< { dist => $dist, by_elem => { $address => [ $package, $name ] } } >>, keyed
by the address of the statement, or
C<< { dist => $dist, by_location => { "$line:$column" => [ $package, $name ] } } >>,
keyed by where the statement starts.  Undef for a file outside F<bin/> and
F<lib/> of a distribution.

The second is for the document that L<Perl::Critic::Distribution/use_document>
holds for the file, which the refresh already walked.  The locations come from
what C<collect> kept, which L<Perl::Critic::Distribution/collected_from> gives,
so the document is not walked again.

It keeps the answer for the document that it was last asked about, because
C<violates> asks once for each sub of a file.

Returns HashRef, or undef.

=head2 FUNCTIONS

These are how the policy reads a distribution.  A caller has no need of them,
and they are documented for whoever changes the policy.

=head3 index_of

    my $index = index_of($dist);

What C<collect> found in each file of F<bin/> and F<lib/> of a
L<Perl::Critic::Distribution>, put together:
C<< { declared => { $package => 1 }, parents => { $package => [ @parents ] }, roles => { $package => [ @roles ] }, requires => { $role => { $sub => 1 } }, defines => { $package => { $sub => 1 } }, users => { $sub => { $package => { $in_sub => 1 } } } } >>.
C<$in_sub> is the qualified name of the sub that the use is in, or the empty
string.

Returns HashRef, the index.

=head3 named_by_role

    my $named = named_by_role( $index, $package, $sub );

Whether a role that C<$package> assumes, directly or through other roles,
requires the sub or defines it.  True also when one of those roles is outside
the distribution, because what it requires is not known.  A loop of roles that
assume each other is followed once.

Returns Bool.

=head3 ancestry

    my ( $chain, $outside ) = ancestry( $index, $package );

C<$package> and each class above it, nearest first, as far as the distribution
declares them.  C<$outside> is true when the last of them has a parent that
the distribution does not declare.  An empty list when a class on the way has
more than one parent, or when the parents loop.

Returns ArrayRef and Bool, or an empty list.

=head3 used_only_below

    my $subclass = used_only_below( $index, $package, $sub );

The subclass of C<$package> that every use of its sub is in, or in a class
below that subclass.  A definition of the same name in a subclass counts as a
use.  Undef when C<$package> itself or anything outside its subclasses uses
the sub, and when nothing uses it.

Returns Str or Undef: the name of the subclass, or undef.

=head3 defined_beside

    my ( $above, @others ) = defined_beside( $index, $package, $sub );

The nearest class above C<$package> that another definition of the sub shares
with it, and the classes that have that definition.  An empty list when there
is none, when a class above C<$package> defines the sub, and when a class above
it is outside the distribution.

Returns a list of Str: the class above, then the other classes.

=head3 collect

    my $found = collect($ppi);

What one L<PPI::Document> declares and uses, as plain data that JSON can hold:
C<< { packages => { $package => { parents => [ ... ], roles => [ ... ], requires => [ ... ], subs => [ ... ] } }, uses => [ [ $package, $in_sub, $name ], ... ], defs => [ [ $package, $name, $line, $column ], ... ] } >>.
C<defs> has each sub statement, where it starts, so that L</subs_in> needs
no walk of a document that the refresh read.
L<Perl::Critic::Distribution> calls it for each file.

Returns HashRef.

=head3 walk

    my $found = walk($ppi);

What C<collect> returns, before it is plain data, and C<defs>: each sub
statement, with its package and its name.  A lexical sub is not a method, and
is left out.  L<Perl::Critic::Distribution/walk> says which package and which
sub each element is in.

Returns HashRef, with C<defs> as an array of C<[ $statement, $package, $name ]>.

=head3 parents_named

    my @parents = parents_named($statement);

The classes that a statement names as the parents of its package, if it is
one that does: C<use parent>, C<use base>, an assignment or a C<push> to
C<@ISA>, or C<extends>.

Returns a list of Str, which is empty for any other statement.

=head3 roles_named

    my @roles = roles_named($statement);

The roles that a statement names with C<with>, if it is a call of C<with>.

Returns a list of Str, which is empty for any other statement.

=head3 requirements_named

    my @subs = requirements_named($statement);

The subs that a statement names with C<requires>, if it is a call of
C<requires>, as a role makes it.

Returns a list of Str, which is empty for any other statement.

=head3 quoted_words

    my @words = quoted_words($statement);

Each string and each C<qw{}> word in a statement.

Returns a list of Str.

=head3 names_used

    my @names = names_used($token);

Each name that a token can use: the name that a method or function call calls,
the last part of it when it is qualified, the name of a C<\&name>, a string or
C<qw{}> word that spells a name, and each method that an interpolating string
calls.

Returns a list of Str, which is empty for a token that uses no name.

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-policy-prohibitmisplacedmethods/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 CONTRIBUTORS

=for stopwords troglodyne-bot troglodyne-robot

=over 4

=item *

troglodyne-bot <troglodyne-bot@users.noreply.github.com>

=item *

troglodyne-robot <trogbot@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
