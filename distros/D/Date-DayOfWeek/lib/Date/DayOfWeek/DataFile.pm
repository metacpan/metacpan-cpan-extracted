package Date::DayOfWeek::DataFile;
use strict;
use warnings;
use Carp;
use File::Spec ();
use JSON::PP ();

require Exporter;
our @ISA       = qw(Exporter);
our @EXPORT_OK = qw( find_data_files read_data_file );
our $VERSION   = '2.000';

our @CARP_NOT = qw( Date::DayOfWeek::Lore Date::DayOfWeek::Cycle );

# Every directory on @INC that has Date/DayOfWeek/$kind/*.json. The first
# file found for a name wins, just as with modules.
sub find_data_files {
    my $kind = shift;
    croak "find_data_files() needs a kind, such as 'Lore' or 'Cycle'"
        unless defined $kind && $kind =~ /^[A-Z][A-Za-z]*$/;
    my %found;
    for my $dir ( grep { defined && !ref } @INC ) {
        my $path = File::Spec->catdir( $dir, 'Date', 'DayOfWeek', $kind );
        next unless -d $path;
        opendir my $dh, $path or next;
        for my $file ( sort readdir $dh ) {
            next unless $file =~ /^([a-z0-9_]+)\.json$/;
            $found{$1} = File::Spec->catfile( $path, $file ) unless exists $found{$1};
        }
        closedir $dh;
    }
    return \%found;
}

# One data file, as a hash reference.
sub read_data_file {
    my $path = shift;
    croak "read_data_file() needs a file name" unless defined $path;
    open my $fh, '<:raw', $path or croak "Cannot read data file $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    my $data = eval { JSON::PP->new->utf8->decode($text) };
    if ( !defined $data ) {
        ( my $why = $@ || 'empty file' ) =~ s/ at \S+ line \d+.*//s;
        croak "Data file $path is not valid JSON: $why";
    }
    croak "Data file $path must hold a JSON object, not a list or a value"
        unless ref $data eq 'HASH';
    return $data;
}

1;

__END__

=head1 NAME

Date::DayOfWeek::DataFile - find and read the data files behind the traditions

=head1 SYNOPSIS

    use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );

    my $files = find_data_files('Lore');      # { wedding => '/.../wedding.json', ... }
    my $data  = read_data_file( $files->{wedding} );

=head1 DESCRIPTION

Traditions (L<Date::DayOfWeek::Lore>) and cycles (L<Date::DayOfWeek::Cycle>)
are stored as JSON files under C<Date/DayOfWeek/Lore/> and
C<Date/DayOfWeek/Cycle/>, next to the modules. This module finds and reads
them. Most people never call it directly.

Files are found on C<@INC>, like modules, so you can add a tradition by
putting a file in C<Date/DayOfWeek/Lore/> under any directory on C<@INC>
(for example with C<use lib>). If two directories have a file with the same
name, the one found first on C<@INC> wins.

The JSON is read with L<JSON::PP>, which comes with Perl 5.14 and later.

=head1 FUNCTIONS

=head2 find_data_files

    my $files = find_data_files('Lore');

Returns a hash reference of name to file path for every
C<Date/DayOfWeek/KIND/*.json> on C<@INC>. The name is the file name without
C<.json>. Only names made of lower-case letters, digits and underscores
count; other files are ignored.

=head2 read_data_file

    my $data = read_data_file($path);

Reads one file and returns its JSON object as a hash reference. It does not
check the contents; L<Date::DayOfWeek::Lore> and L<Date::DayOfWeek::Cycle>
do that.

=head1 ERRORS

=over 4

=item find_data_files() needs a kind, such as 'Lore' or 'Cycle'

The argument is missing, or is not a capitalized word.

=item read_data_file() needs a file name

No file name was given.

=item Cannot read data file ...

The file does not exist or cannot be opened.

=item Data file ... is not valid JSON: ...

The file is not JSON. The message says what JSON::PP found wrong.

=item Data file ... must hold a JSON object, not a list or a value

The file is JSON, but its top level is not an object (C<{ ... }>).

=back

=head1 SEE ALSO

L<Date::DayOfWeek::Lore>, L<Date::DayOfWeek::Cycle>, L<JSON::PP>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2001-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

=cut
