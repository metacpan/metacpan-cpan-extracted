package Data::Frame::IO::Columnar;
$Data::Frame::IO::Columnar::VERSION = '0.006006';
# ABSTRACT: Partial class for Data::Frame conversion from rows, JSONL, Parquet, DuckDB, and to 2D PDL

use Data::Frame::Role;
use namespace::autoclean;

use Carp qw(croak);
use JSON::PP ();
use PDL::Core qw(pdl cat);
use Ref::Util qw(is_plain_arrayref is_plain_hashref);
use Scalar::Util qw(blessed openhandle);

use Data::Frame::Util qw(guess_and_convert_to_pdl);


classmethod from_rows ($rows, :$col_names=undef) {
    croak 'from_rows requires an arrayref of hashrefs'
      unless is_plain_arrayref($rows);
    return $class->new( columns => [] ) unless @$rows;

    my @names;
    if ( defined $col_names ) {
        @names = @$col_names;
    }
    else {
        my %seen;
        for my $r (@$rows) {
            croak 'each row in from_rows must be a hashref'
              unless is_plain_hashref($r);
            for my $k ( sort keys %$r ) {
                push @names, $k unless $seen{$k}++;
            }
        }
    }

    my @columns;
    for my $name (@names) {
        my @vals = map { $_->{$name} } @$rows;
        push @columns, $name => guess_and_convert_to_pdl( \@vals );
    }
    return $class->new( columns => \@columns );
}


classmethod from_jsonl ($file, :$col_names=undef) {
    croak 'from_jsonl requires a file path or filehandle'
      unless defined $file;

    my $fh;
    my $close_fh = 0;
    if ( openhandle($file) ) {
        $fh = $file;
    }
    else {
        my $path = blessed($file) ? "$file" : $file;
        open $fh, '<:encoding(UTF-8)', $path
          or croak "Cannot open JSONL file '$path': $!";
        $close_fh = 1;
    }

    my @rows;
    while ( my $line = <$fh> ) {
        next if $line =~ /\A\s*\z/;
        my $row = JSON::PP::decode_json($line);
        croak 'JSONL lines must decode to JSON objects'
          unless is_plain_hashref($row);
        push @rows, $row;
    }
    close $fh if $close_fh;

    return $class->from_rows( \@rows,
        ( defined $col_names ? ( col_names => $col_names ) : () ) );
}


classmethod from_parquet ($path) {
    croak 'from_parquet requires an existing file path'
      unless defined $path && -f "$path";
    my $mod = 'PDL::IO::Arrow';
    eval "require $mod; 1"
      or croak "from_parquet requires optional module $mod: $@";
    my $cols = PDL::IO::Arrow::rparquet("$path");
    croak 'PDL::IO::Arrow::rparquet did not return a hashref'
      unless is_plain_hashref($cols);
    my @ordered = map { $_ => $cols->{$_} } sort keys %$cols;
    return $class->new( columns => \@ordered );
}


classmethod from_duckdb ($sql, :$db=':memory:', :$params=[]) {
    croak 'from_duckdb requires a SQL query string'
      unless defined $sql && length $sql;
    my $mod = 'PDL::IO::DuckDB';
    eval "require $mod; 1"
      or croak "from_duckdb requires optional module $mod: $@";
    my $conn = $mod->new( db => $db );
    my $cols = $conn->query( $sql, @$params );
    croak 'PDL::IO::DuckDB->query did not return a hashref'
      unless is_plain_hashref($cols);
    my @ordered = map { $_ => $cols->{$_} } sort keys %$cols;
    return $class->new( columns => \@ordered );
}


method to_pdl (@cols) {
    if ( !@cols ) {
        for my $name ( @{ $self->column_names } ) {
            my $col = $self->column($name);
            next if blessed($col) && $col->isa('PDL::SV');
            next if blessed($col) && $col->isa('PDL::Factor');
            push @cols, $name;
        }
    }
    croak 'to_pdl: no numeric columns selected' unless @cols;
    my @vecs = map { $self->column($_) } @cols;
    return cat(@vecs);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Data::Frame::IO::Columnar - Partial class for Data::Frame conversion from rows, JSONL, Parquet, DuckDB, and to 2D PDL

=head1 VERSION

version 0.006006

=head1 METHODS

=head2 from_rows

    my $df = Data::Frame->from_rows(\@rows, col_names => \@cols);

Create a L<Data::Frame> from an arrayref of hashrefs. Column types are inferred
using L<Data::Frame::Util/guess_and_convert_to_pdl>.

=head2 from_jsonl

    my $df = Data::Frame->from_jsonl("data.jsonl");
    my $df = Data::Frame->from_jsonl($fh);

Create a L<Data::Frame> from a newline-delimited JSON (JSONL) file path,
L<Path::Tiny> object, or open filehandle. Blank lines are skipped.

=head2 from_parquet

    my $df = Data::Frame->from_parquet("table.parquet");

Create a L<Data::Frame> from an Apache Parquet file using the optional
L<PDL::IO::Arrow> module (C<rparquet>).

=head2 from_duckdb

    my $df = Data::Frame->from_duckdb(
        'SELECT x, y FROM read_parquet(?)',
        db     => ':memory:',
        params => ['table.parquet'],
    );

Create a L<Data::Frame> from a DuckDB SQL query using the optional
L<PDL::IO::DuckDB> module.

=head2 to_pdl

    my $mat = $df->to_pdl('x', 'y');
    my $mat = $df->to_pdl();    # all numeric PDL columns

Pack selected columns (or all numeric PDL columns when omitted) into a 2D
L<PDL> ndarray of shape C<[nrows, ncols]>.

=head1 AUTHORS

=over 4

=item *

Zakariyya Mughal <zmughal@cpan.org>

=item *

Stephan Loyd <sloyd@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014, 2019-2022 by Zakariyya Mughal, Stephan Loyd.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
