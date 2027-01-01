package App::fperlcritic::Cost 0.006;

# ABSTRACT: What each policy costs, kept on disk between checks

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Cpanel::JSON::XS       ();
use File::Basename         ();
use File::Path             ();
use File::Slurper          ();
use File::Slurper::Temp    ();
use File::Spec             ();
use IO::Compress::Gzip     ();
use IO::Uncompress::Gunzip ();
use Readonly               ();
use Scalar::Util           ();

use App::fperlcritic ();


# What the file holds.  A file of another format is read as empty.
Readonly::Scalar my $FORMAT => 1;

# How far one measurement moves the average: a quarter of the way.  No test
# chose it, as "How far to trust the figure" in the POD says.
Readonly::Scalar my $WEIGHT => 0.25;

# A store of costs, read from its file.
# @param   file  Maybe[Str]  where it is kept, by default C<default_file>.  undef keeps it in memory only.
# @returns App::fperlcritic::Cost  the store
# @example my $cost = App::fperlcritic::Cost->new( file => '/bogus/cost.json.gz' );
sub new {
    my ( $class, %opts ) = @_;
    my $file = exists $opts{file} ? $opts{file} : $class->default_file;
    my $self = bless { file => $file, policies => {}, measured => [] }, $class;
    $self->load;
    return $self;
}

# Where the store is kept when C<new> is not told.
# @returns Maybe[Str]  the path, or undef when neither C<XDG_CACHE_HOME> nor C<HOME> is set
# @example my $file = App::fperlcritic::Cost->default_file;
sub default_file {
    my $base = $ENV{XDG_CACHE_HOME} || ( $ENV{HOME} && File::Spec->catdir( $ENV{HOME}, '.cache' ) ) or return;
    return File::Spec->catfile( $base, 'fperlcritic', 'cost.json.gz' );
}

# Read the file again, and keep what this process measured and did not save.
# A process that forks a child for each check calls it to learn what the
# children saved.
# @returns Bool  true when the file was read
# @example $cost->load;
sub load {
    my ($self) = @_;
    my $stamp = $self->_stamp;
    return $self->{read} if defined $stamp && defined $self->{stamp} && $stamp eq $self->{stamp};
    $self->{stamp} = $stamp;
    my $read = $self->_read;
    $self->{policies} = $read // {};
    foreach my $measured ( @{ $self->{measured} } ) { _average( $self->{policies}, @$measured ) }
    $self->{read} = defined $read;
    return $self->{read};
}

# The cost of a policy, in seconds for each line, measured on its version
# that is loaded.
# @param   class  Str  the class of the policy
# @returns Maybe[Num]  the seconds for each line, or undef when no check measured this version
# @example my $per_line = $cost->per_line( ref $policy );
sub per_line {
    my ( $self, $class ) = @_;
    my $entry = $self->{policies}{$class} or return;
    return if $entry->{version} ne _version($class);
    return $entry->{per_line};
}

# Add what each policy took on one check.
# @param   lines    Int  how many lines the document has
# @param   seconds  HashRef[Num]  the seconds that each policy took, by its class
# @returns Int  how many measurements it added
# @example $cost->record( 3000, { ref $policy => 0.038 } );
sub record {
    my ( $self, $lines, $seconds ) = @_;
    $lines = 1 if !$lines || $lines < 1;
    foreach my $class ( sort keys %$seconds ) {
        my $measured = [ $class, _version($class), $seconds->{$class} / $lines ];
        push @{ $self->{measured} }, $measured;
        _average( $self->{policies}, @$measured );
    }
    return scalar keys %$seconds;
}

# Write what this process measured into the file, over what other processes
# saved since this one read it.
# @returns Bool  true when the file was written, false when there was nothing to write, no file, or the write failed
# @example $cost->save;
sub save {
    my ($self) = @_;
    my $file = $self->{file};
    return 0 if !defined $file || !@{ $self->{measured} };

    my $policies = $self->_read // {};
    foreach my $measured ( @{ $self->{measured} } ) { _average( $policies, @$measured ) }
    my $json = Cpanel::JSON::XS->new->canonical->encode( { format => $FORMAT, policies => $policies } );
    IO::Compress::Gzip::gzip( \$json => \my $gz ) or return 0;

    File::Path::make_path( File::Basename::dirname($file), { error => \my $errors } );
    return 0 if @$errors;
    return 0 if !eval { File::Slurper::Temp::write_binary( $file, $gz ); 1 };

    $self->{policies} = $policies;
    $self->{measured} = [];
    $self->{stamp}    = $self->_stamp;
    $self->{read}     = 1;
    return 1;
}

# The stamp of the file, which changes when another process saves it, or
# undef when there is no file.  A save replaces the file, so it has a new
# inode even in the same second.
sub _stamp {
    my ($self) = @_;
    return if !defined $self->{file};
    return App::fperlcritic::stamp( $self->{file} );
}

# The policies in the file, or undef when there is no file that this version
# can read.
sub _read {
    my ($self) = @_;
    my $file = $self->{file};
    return if !defined $file;
    my $read = eval {
        my $gz = File::Slurper::read_binary($file);
        IO::Uncompress::Gunzip::gunzip( \$gz => \my $json ) or return;
        Cpanel::JSON::XS->new->decode($json);
    };
    return if ref $read ne 'HASH' || ( $read->{format} // 0 ) ne $FORMAT || ref $read->{policies} ne 'HASH';

    # An entry that is not a version and a number would stop a check that
    # compares it, so it is left out.
    my $policies = $read->{policies};
    foreach my $class ( keys %$policies ) {
        my $entry = $policies->{$class};
        next if ref $entry eq 'HASH' && defined $entry->{version} && !ref $entry->{version} && Scalar::Util::looks_like_number( $entry->{per_line} );
        delete $policies->{$class};
    }
    return $policies;
}

# Move the average of a policy toward one measurement, or start it there
# when the policy has none for this version.
sub _average {
    my ( $policies, $class, $version, $per_line ) = @_;
    my $entry = $policies->{$class};
    if ( ref $entry ne 'HASH' || ( $entry->{version} // q{} ) ne $version || !defined $entry->{per_line} ) {
        $policies->{$class} = { version => $version, per_line => $per_line };
        return;
    }
    $entry->{per_line} += ( $per_line - $entry->{per_line} ) * $WEIGHT;
    return;
}

# The version of a loaded policy, as the store keys it.
sub _version {
    my ($class) = @_;
    my $version = eval { $class->VERSION };
    return defined $version ? "$version" : q{};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Cost - What each policy costs, kept on disk between checks

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use App::fperlcritic::Cost;

    my $cost = App::fperlcritic::Cost->new;

    # Seconds for each line of a document, from the checks before this one.
    my $per_line = $cost->per_line('Perl::Critic::Policy::Variables::ProhibitReusedNames');

    # After a check of 3000 lines: what each policy took, in seconds.
    $cost->record( 3000, { 'Perl::Critic::Policy::Variables::ProhibitReusedNames' => 0.038 } );
    $cost->save;

=head1 DESCRIPTION

A check runs the policies from one queue, the most expensive first, so that
the last policy to finish is a cheap one.  That order needs the cost of each
policy before the check starts.  This store keeps what each policy cost on
the checks before, for each line of the document, so that a new process
knows the order without a check of its own.

Each policy has one figure, a moving average of the seconds for each line,
so that one slow check moves it only part of the way.  A figure belongs to
the version of the policy that it was measured on.  After an upgrade of the
policy, the store has no figure for it until a check measures one.

The store is one file, JSON compressed with gzip, in
F<$XDG_CACHE_HOME/fperlcritic>, or F<~/.cache/fperlcritic> when
C<XDG_CACHE_HOME> is not set.  C<save> reads the file again and adds only
what this process measured, then replaces the file whole, so a reader never
sees half of it.  Two processes that save at the same time can each lose the
measurements of the other, which costs the order a little and nothing else.
A file that cannot be read or written costs the same.

=head2 How far to trust the figure

The figure is good enough to put the expensive policies before the cheap
ones, which is all that the queue asks of it.  It is not a forecast of what
a check will take.  These are its limits:

=over

=item The weight is not measured.

Each measurement moves the average a quarter of the way toward it, so the
figure follows about the last four checks.  That weight is a common choice
for exponential smoothing, and no test chose it.  A larger weight follows
the file of the last check, which suits an editor that checks one file again
and again.  A smaller weight averages over many files, which suits a check
of a whole tree.  Which one gives the better order is an open question.

=item A cost for each line is a coarse measure.

A policy costs more for some lines than for others.  A file that is mostly
POD and a file of dense code give one policy different costs for each line.
These differences are probably larger than the noise from one check to the
next, and the store keeps one figure for every file.

=item The first check in a process costs more.

A policy that loads a module the first time that it runs pays for the load
in the check that measures it.  So a check in a new process records a
figure that is too high.

=back

An error in the figure costs time only when it swaps two expensive policies
in the queue.  Then the check takes longer, and it still gives the same
violations.

=head1 METHODS

=head2 default_file

Where the store is kept when C<new> is not told.

Returns Maybe[Str], the path, or undef when neither C<XDG_CACHE_HOME> nor C<HOME> is set.

    my $file = App::fperlcritic::Cost->default_file;

=head2 load

Read the file again, and keep what this process measured and did not save. A process that forks a child for each check calls it to learn what the children saved.

Returns Bool, true when the file was read.

    $cost->load;

=head2 new(file)

A store of costs, read from its file.

=over 4

=item file

Maybe[Str] - where it is kept, by default C<default_file>.  undef keeps it in memory only.

=back

Returns a App::fperlcritic::Cost object, the store.

    my $cost = App::fperlcritic::Cost->new( file => '/bogus/cost.json.gz' );

=head2 per_line(class)

The cost of a policy, in seconds for each line, measured on its version that is loaded.

=over 4

=item class

Str - the class of the policy

=back

Returns Maybe[Num], the seconds for each line, or undef when no check measured this version.

    my $per_line = $cost->per_line( ref $policy );

=head2 record(lines, seconds)

Add what each policy took on one check.

=over 4

=item lines

Int - how many lines the document has

=item seconds

HashRef[Num] - the seconds that each policy took, by its class

=back

Returns Int, how many measurements it added.

    $cost->record( 3000, { ref $policy => 0.038 } );

=head2 save

Write what this process measured into the file, over what other processes saved since this one read it.

Returns Bool, true when the file was written, false when there was nothing to write, no file, or the write failed.

    $cost->save;

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::fperlcritic|App::fperlcritic>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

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
