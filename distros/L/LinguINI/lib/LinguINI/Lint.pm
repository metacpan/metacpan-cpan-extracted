package LinguINI::Lint;
use v5.36;
no warnings 'utf8';  # a file can have surrogates, which LinguINI takes

use LinguINI ();

our $VERSION = '1.001';

# a space other than a space or tab, or a character with no width, at an end
my $odd_space = qr/\A[\s\x{200B}\x{FEFF}]|[\s\x{200B}\x{FEFF}]\z/;

=encoding utf8

=head1 NAME

LinguINI::Lint - Report the problems in an INI file

=head1 SYNOPSIS

	use LinguINI::Lint;

	my $problems = LinguINI::Lint->check_file( 'app.ini' );

	# or decoded text
	my $from_string = LinguINI::Lint->check_string( $text );

	foreach my $problem ( $problems->@* ) {
		print "$problem->{line}: $problem->{level}: $problem->{type}\n";
		}

=head1 DESCRIPTION

This finds every problem in an INI file, where L<LinguINI> stops at the
first. It also warns about things that LinguINI accepts but that you
probably didn't mean.

=head2 Methods

Each method returns an array reference of problems in line order, which is
empty if there aren't any.

=over 4

=item CLASS->check_file( FILE )

Check the contents of C<FILE>. It dies if it can't read the file.

=item CLASS->check_string( TEXT )

Check C<TEXT>, which should be Perl character data.

=back

=cut

sub check_file ( $class, $path = undef ) {
	LinguINI::_croak( 'No file name' ) unless defined $path and length $path;

	local( $!, $@, $/ );
	open my $fh, '<:raw', $path or LinguINI::_croak( "Could not open '$path': $!" );
	# the same as in read_fh
	$! = 0;
	my $text = readline $fh;
	my $error = $!;
	LinguINI::_croak( "Could not read '$path': $error" )
		if $error and ( ! defined $text or $fh->error > 0 );

	my $problems = _check( $text // '', 1 );
	$_->{file} = "$path" foreach @$problems;
	return $problems;
	}

sub check_string ( $class, $text = undef ) {
	LinguINI::_croak( 'No text to parse' ) unless defined $text;

	local( $!, $@ );
	return _check( $text, 0 );
	}

# the lines of a file are bytes to decode, and those of a string are text
sub _check ( $text, $from_file ) {
	local $SIG{__DIE__};  # the errors from the parser are caught here

	# Report only the first \r, since some files have one in every line. The
	# rest of the checks are for what the text would be with none.
	my @problems;
	if( ( my $at = index $text, "\r" ) >= 0 ) {
		my $line = 1 + substr( $text, 0, $at ) =~ tr/\n//;
		push @problems, { type => 'carriage-return', level => 'error', line => $line };
		$text =~ tr/\r//d;
		}

	my @parts = split /\n/, $text, -1;

	# the name of the current section, or undef if a bad header hides it
	my $section = '.';

	# the line where each name was first used, and the first spelling of
	# each name without regard to case
	my( %sections, %section_spellings, %keys, %key_spellings );

	my $last = @parts;
	my $next = 1;

	while( $next <= $last ) {
		# get a line, and the ones that it continues on
		my $number = $next;
		my( @lines, @errors, @others );
		while( 1 ) {
			my $part = $parts[ $next - 1 ];
			push @errors, [ 'not-utf8', $next ] if $from_file and ! utf8::decode( $part );
			push @others, [ 'nul', line => $next ] if index( $part, "\0" ) >= 0;
			push @lines, $part;
			last if ++$next > $last or ! _continues( $part );
			}
		my $line = join "\n", @lines;

		# the parser says what a line is. After a newline, it doesn't take a
		# byte order mark as the start of a file.
		my $config;
		unless( @errors ) {
			$config = eval { LinguINI->_parse( $number == 1 ? $line : "\n$line", 'the line' )->{data} }
				or push @errors, [ 'syntax', $number ];
			}

		if( @errors ) {
			# a line that wasn't decoded still has the bytes of a mark
			$section = undef if $line =~ /\A(?:\x{FEFF}|\xEF\xBB\xBF)?[ \t]*\[/;

			foreach my $error ( @errors ) {
				my( $type, $where ) = @$error;
				my %problem = ( type => $type, level => 'error', line => $where );
				$problem{text} = $line =~ s/\\[ \t]*\n[ \t]*//gr if $type eq 'syntax';
				push @problems, \%problem;
				}
			next;
			}

		my @found;
		my( $name ) = keys %$config;

		# a blank line or a comment
		if( ! defined $name ) {}
		# a key, which the parser calls global since it has only this line
		elsif( $name eq '.' ) {
			my( $key, $value ) = $config->{$name}->%*;
			my %about = ( key => $key );

			if( defined $section ) {
				$about{section} = $section;

				if( exists $keys{$section}{$key} ) {
					push @found, [ 'repeated-key', %about, first => $keys{$section}{$key} ];
					}
				else {
					$keys{$section}{$key} = $number;
					my $other = $key_spellings{$section}{ fc $key } //= $key;
					push @found, [ 'key-case', %about, other => $other, first => $keys{$section}{$other} ]
						if $other ne $key;
					}
				}

			push @found, [ 'quoted-value', %about, value => $value ]
				if $value =~ /\A(?:".*"|'.*')\z/s;
			# the parser takes off double quotes, and those make it clear
			my $quoted = $value !~ /\A"/ && $line =~ /\A[^=]*=(?:[ \t]|\\[ \t]*\n)*"/;
			push @found, [ 'comment-in-value', %about, value => $value ]
				if ! $quoted and $value =~ /[ \t][;#][^ \t]|[^ \t][;#][ \t]/;

			# A \ at the end of a value takes in the next line, even if that was
			# meant to be a key. Leading space or quotes say it wasn't.
			foreach my $index ( $quoted ? () : 1 .. $#lines ) {
				next if $lines[$index] =~ /\A[ \t]/ or ! grep /=/, @lines[ 0 .. $index - 1 ];
				my $inside = eval { LinguINI->_parse( "\n$lines[$index]", 'the line' )->{data}{'.'} } or next;
				push @found, [ 'key-in-value', %about, line => $number + $index, other => keys %$inside ];
				}
			push @found, [ 'odd-space', %about ] if $key =~ $odd_space;
			push @found, [ 'odd-space', %about, value => $value ] if $value =~ $odd_space;
			}
		# a section header
		else {
			$section = $name;

			if( exists $sections{$name} ) {
				push @found, [ 'repeated-section', section => $name, first => $sections{$name} ];
				}
			else {
				$sections{$name} = $number;
				my $other = $section_spellings{ fc $name } //= $name;
				push @found, [ 'section-case', section => $name, other => $other, first => $sections{$other} ]
					if $other ne $name;
				}

			push @found, [ 'odd-space', section => $name ] if $name =~ $odd_space;
			}

		foreach my $found ( @found, @others ) {
			my( $type, %about ) = @$found;
			push @problems, { type => $type, level => 'warning', line => $number, %about };
			}
		}

	return [ sort { $a->{line} <=> $b->{line} } @problems ];
	}

# Whether the next line is part of this one. The parser knows, since a mark on
# a line of its own is a syntax error there.
sub _continues ( $line ) {
	return 0 if index( $line, '\\' ) < 0;
	my $mark = "\x{10FFFF}";
	return 1 if eval { LinguINI->_parse( "$line\n$mark", 'the line' ) };
	return $@ =~ /\ASyntax error at line 1 of the line: '.*$mark' at /s;
	}

=head1 PROBLEMS

Each problem is a hash. These keys are in all of them:

	type     one of the types below
	level    error or warning
	line     the line number

The rest are there when they apply:

	file     the path, from check_file
	text     the line, for a syntax error
	section  the section name, or "." for global keys
	key      the key
	value    the value
	first    the line where the name was first used
	other    the earlier name that differs only in case, or the name of
	         the key in the value

=head2 Errors

L<LinguINI> refuses a file that has any of these.

=over 4

=item carriage-return

The line has a C<\r>, such as when lines end in C<\r\n>. Only the first such
line is reported.

=item not-utf8

The line isn't UTF-8.

=item syntax

The line isn't a key and value, a section header, a comment, or blank.

=back

=head2 Warnings

L<LinguINI> accepts these.

=over 4

=item repeated-key

The key is already in this section. The last value wins.

=item repeated-section

The section is already in the file. LinguINI merges them.

=item key-case

The key differs only in case from another one in this section.

=item section-case

The section name differs only in case from another one.

=item quoted-value

The value has quotes around it that LinguINI doesn't take off, such as
C<'Bob'>.

=item comment-in-value

The value has something that looks like a comment but isn't one, such as
C<80 ;note>.

=item key-in-value

The value continues onto a line that looks like another key, since the line
before it ends with a C<\>. If that C<\> is part of the value, put the value in
quotes.

=item odd-space

A section name, key, or value starts or ends with an unusual space, such as
a no-break space.

=item nul

The line has a NUL character.

=back

=head1 SEE ALSO

L<LinguINI>, L<lintguini>

=head1 SOURCE AVAILABILITY

This source is in GitHub:

	https://github.com/briandfoy/linguini

=head1 AUTHOR

brian d foy, C<< <briandfoy@pobox.com> >>

=head1 COPYRIGHT AND LICENSE

Copyright © 2026-2027, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

__PACKAGE__;
