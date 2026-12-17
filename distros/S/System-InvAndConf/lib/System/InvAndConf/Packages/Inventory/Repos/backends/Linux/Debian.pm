package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use File::Basename                                 qw(basename);
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Inventory::Repos qw();
use System::InvAndConf::Util                       qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian - apt repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</etc/apt/sources.list> and the C<.list> and C<.sources> (deb822)
files in C</etc/apt/sources.list.d>, for the host or a root. Each file
is one repo, named for the file without its extension or the
C<NAME-> prefix of one it manages, NAME being
L<System::InvAndConf::Util/tool_name>, or C<sources.list> for the
main one. If two files would have the same name, such as C<docker.list>
and C<dangernoodle-docker.sources>, both are named by their full file
name. A file with no entries is left out.

A repo is enabled if any of its entries are, and signed unless any
entry has C<trusted=yes>. The key is the C<signed-by> of the entries,
none meaning the system's keyrings.

Commented out one line entries are not listed, except those disabled by
L<System::InvAndConf::Packages::Config::Repos>, which start with
C<#NAME-disabled#>, see L</disabled_marker>.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
C</etc/apt> can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}
	return undef if !-d $root . '/etc/apt';

	my @files;
	my $sources_list = $root . '/etc/apt/sources.list';
	if ( -f $sources_list ) {
		push( @files, $sources_list );
	}
	push(
		@files,
		System::InvAndConf::Packages::Inventory::Repos->files_in(
			$root . '/etc/apt/sources.list.d',
			qr/\.(?:list|sources)\z/
		)
	);

	# Names to the indexes in @repos using them, to find clashes.
	my @repos;
	my %names;
	foreach my $path (@files) {
		my $text = read_file( $path, err_mode => 'quiet' );
		next if !defined($text);
		my $entries;
		if ( $path =~ /\.sources\z/ ) {
			$entries = parse_deb822($text);
		} else {
			$entries = parse_list($text);
		}
		next if !defined( $entries->[0] );

		my $file = substr( $path, length($root) );
		my %repo = %{ summarize($entries) };
		$repo{name}    = basename($file);
		$repo{file}    = $file;
		$repo{managed} = 0;
		if ( $file ne '/etc/apt/sources.list' ) {
			$repo{name} =~ s/\.[^.]+\z//;
		}
		my $tool_name = System::InvAndConf::Util::tool_name();
		if ( $repo{name} =~ s/\A\Q$tool_name\E-// ) {
			$repo{managed} = 1;
		}
		# the index this repo is about to get in @repos
		my $repo_index = scalar(@repos);
		push( @{ $names{ $repo{name} } }, $repo_index );
		push( @repos,                     \%repo );
	} ## end foreach my $path (@files)

	# names used by more than one file fall back to the file name
	foreach my $name ( keys(%names) ) {
		next if scalar( @{ $names{$name} } ) < 2;
		foreach my $index ( @{ $names{$name} } ) {
			$repos[$index]{name} = basename( $repos[$index]{file} );
		}
	}

	return [ sort { $a->{name} cmp $b->{name} } @repos ];
} ## end sub collect

=head2 summarize

Rolls the entries of a file, from L</parse_list> or L</parse_deb822>,
into the fields of a repo, all but C<name>, C<file>, and C<managed>.

    summarize( [ { type => 'deb', uri => 'https://x', suite => 'trixie', components => ['main'], enabled => 1 } ] );
    # { url => 'https://x', enabled => 1, signed => 1, key => undef, priority => undef,
    #   extra => { types => 'deb', suites => 'trixie', components => 'main' } }

=cut

sub summarize {
	my ($entries) = @_;

	my %summary = (
		url      => join_unique( map { $_->{uri} } @{$entries} ),
		enabled  => 0,
		signed   => 1,
		key      => join_unique( map { $_->{signed_by} } @{$entries} ),
		priority => undef,
		extra    => {},
	);
	foreach my $entry ( @{$entries} ) {
		if ( $entry->{enabled} ) {
			$summary{enabled} = 1;
		}
		if ( $entry->{trusted} ) {
			$summary{signed} = 0;
		}
	}

	my %lists = (
		types      => [ map { $_->{type} } @{$entries} ],
		suites     => [ map { $_->{suite} } @{$entries} ],
		components => [ map { @{ $_->{components} } } @{$entries} ],
	);
	foreach my $list ( keys(%lists) ) {
		my $value = join_unique( @{ $lists{$list} } );
		if ( defined($value) ) {
			$summary{extra}{$list} = $value;
		}
	}

	return \%summary;
} ## end sub summarize

=head2 join_unique

Returns the defined values given, each only once, in order, space
separated, or undef if there are none.

    join_unique( 'main', undef, 'contrib', 'main' );    # 'main contrib'

=cut

sub join_unique {
	my (@values) = @_;

	my %seen;
	my @kept;
	foreach my $value (@values) {
		next if !defined($value);
		next if $seen{$value};
		$seen{$value} = 1;
		push( @kept, $value );
	}
	return undef if !defined( $kept[0] );

	return join( ' ', @kept );
} ## end sub join_unique

=head2 disabled_marker

Returns what a one line entry disabled by
L<System::InvAndConf::Packages::Config::Repos> starts with, so those can
be told from lines commented out by hand. The name is
L<System::InvAndConf::Util/tool_name>.

    disabled_marker();    # '#dangernoodle-disabled# '

=cut

sub disabled_marker {
	return '#' . System::InvAndConf::Util::tool_name() . '-disabled# ';
}

=head2 parse_list

Parses a one line style sources list, returning an array ref of hash
refs of C<type>, C<uri>, C<suite>, C<components>, an array ref,
C<enabled>, C<trusted>, and C<signed_by>, or undef if not set.

    parse_list("deb [signed-by=/etc/apt/keyrings/x.asc] https://x trixie main\n");
    # [ { type => 'deb', uri => 'https://x', suite => 'trixie', components => ['main'], enabled => 1, trusted => 0,
    #     signed_by => '/etc/apt/keyrings/x.asc' } ]

=cut

sub parse_list {
	my ($text) = @_;

	my $disabled_marker = disabled_marker();
	my @entries;
	foreach my $line ( split( /\n/, $text ) ) {
		my $enabled = 1;
		if ( index( $line, $disabled_marker ) == 0 ) {
			$line    = substr( $line, length($disabled_marker) );
			$enabled = 0;
		}
		$line =~ s/#.*\z//;
		next if $line !~ /\A\s*(deb|deb-src)\s+(?:\[([^\]]*)\]\s+)?(\S+)\s+(\S+)\s*(.*?)\s*\z/;
		my $type       = $1;
		my $options    = $2 // '';
		my $uri        = $3;
		my $suite      = $4;
		my $components = $5;
		my %options;

		foreach my $option ( split( ' ', $options ) ) {
			# name=value, or name+= and name-= which add to or take from it
			if ( $option =~ /\A([A-Za-z][A-Za-z0-9\-]*?)[+\-]?=(.*)\z/ ) {
				my $option_name  = lc($1);
				my $option_value = $2;
				$options{$option_name} = $option_value;
			}
		}
		push(
			@entries,
			{
				type       => $type,
				uri        => $uri,
				suite      => $suite,
				components => [ split( ' ', $components ) ],
				enabled    => $enabled,
				trusted    => System::InvAndConf::Packages::Inventory::Repos->is_true( $options{trusted}, 0 ),
				signed_by  => $options{'signed-by'},
			}
		);
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \@entries;
} ## end sub parse_list

=head2 parse_deb822

Parses a deb822 style C<.sources> file, returning the same as
L</parse_list>, an entry per type, URI, and suite of each stanza. A key
in the file itself is given as C<inline>.

    parse_deb822("Types: deb\nURIs: https://x\nSuites: trixie\nComponents: main\nEnabled: no\n");
    # [ { type => 'deb', uri => 'https://x', suite => 'trixie', components => ['main'], enabled => 0, trusted => 0,
    #     signed_by => undef } ]

=cut

sub parse_deb822 {
	my ($text) = @_;

	my @stanzas;
	my %fields;
	my $last;
	foreach my $line ( split( /\n/, $text ) ) {
		next if $line =~ /\A#/;
		if ( $line =~ /\A\s*\z/ ) {
			# a blank line ends the stanza
			if (%fields) {
				my %stanza = %fields;
				push( @stanzas, \%stanza );
			}
			%fields = ();
			undef($last);
		} elsif ( $line =~ /\A([A-Za-z0-9\-]+)\s*:\s*(.*?)\s*\z/ ) {
			my $field_name  = lc($1);
			my $field_value = $2;
			$last = $field_name;
			$fields{$last} = $field_value;
		} elsif ( defined($last) && $line =~ /\A\s+(.*?)\s*\z/ ) {
			# an indented line continues the last field
			my $continuation = $1;
			$fields{$last} .= "\n" . $continuation;
		}
	} ## end foreach my $line ( split( /\n/, $text ) )
	# the last stanza, if the text does not end with a blank line
	if (%fields) {
		my %stanza = %fields;
		push( @stanzas, \%stanza );
	}

	my @entries;
	foreach my $stanza (@stanzas) {
		my $signed_by = $stanza->{'signed-by'};
		if ( defined($signed_by) ) {
			if ( $signed_by =~ /BEGIN PGP/ ) {
				# a key given inline in the stanza
				$signed_by = 'inline';
			} else {
				# collapse whitespace, as a list of key files may span lines
				$signed_by = join( ' ', split( ' ', $signed_by ) );
			}
		}
		foreach my $type ( split( ' ', $stanza->{types} // '' ) ) {
			foreach my $uri ( split( ' ', $stanza->{uris} // '' ) ) {
				foreach my $suite ( split( ' ', $stanza->{suites} // '' ) ) {
					push(
						@entries,
						{
							type       => $type,
							uri        => $uri,
							suite      => $suite,
							components => [ split( ' ', $stanza->{components} // '' ) ],
							enabled    =>
								System::InvAndConf::Packages::Inventory::Repos->is_true( $stanza->{enabled}, 1 ),
							trusted =>
								System::InvAndConf::Packages::Inventory::Repos->is_true( $stanza->{trusted}, 0 ),
							signed_by => $signed_by,
						}
					);
				} ## end foreach my $suite ( split( ' ', $stanza->{suites...}))
			} ## end foreach my $uri ( split( ' ', $stanza->{uris} //...))
		} ## end foreach my $type ( split( ' ', $stanza->{types}...))
	} ## end foreach my $stanza (@stanzas)

	return \@entries;
} ## end sub parse_deb822

1;
