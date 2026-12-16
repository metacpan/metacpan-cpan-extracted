package CPAN::MetaCurator::Database;

use boolean;
use feature 'say';
use parent 'CPAN::MetaCurator::Config';
use warnings qw(FATAL utf8); # Fatalize encoding glitches.

use Data::Dumper::Concise; # For Dumper().
use DateTime::Tiny;

use DBI;
use DBIx::Admin::CreateTable;
use DBIx::Simple;

use Data::Dumper::Concise; # For Dumper().

use File::Spec;
use File::Slurper 'read_lines';

use HTML::Escape 'escape_html';

use Mew;
use Mojo::JSON qw/from_json/;

use Switch::Declare;		# For switch.
use Syntax::Keyword::Match;	# For match.

use Text::CSV::Encoded;

use Tree::DAG_Node;

has -column_names => (ArrayRef, default => sub{return []}, chained => 1);

has -creator => (Object, default => sub{return Ref}, chained => 1);

has -db => (Any, default => sub{return ''}, chained => 1);

has -dbh => (Any, default => sub{return ''}, chained => 1);

has -engine => (Str, default => sub{return ''}, chained => 1);

has -include_packages => (Bool, default => sub{return 0}, chained => 1);

has input_path => (Str, default => sub{return ''}, chained => 1);

has -metapackager_db => (Any, default => sub{return ''}, chained => 1);

has -metapackager_dbh => (Any, default => sub{return ''}, chained => 1);

has output_path => (Str, default => sub{return ''}, chained => 1);

has -packages_path => (Str, default => sub{return '/tmp/02packages.details.txt'}, chained => 1);

has -pad => (HashRef, default => sub{return {} }, chained => 1);

has -time_option => (Str, default => sub{return ''}, chained => 1);

our $leaf_id;

our %seen;

our $VERSION = '1.35';

# --------------------------------------------------

sub build_dag_item
{
	my($self, $item, $token) = @_;

	my(@components);
	my($text, $type);

	@components	= split(' - ', $token);
	$text		= ($#components < 1) ? $components[0] : $components[1];
	$type		= switch ($components[0])
	{
		case /^\[?\[?[A-Za-z]+\d?\d?\]?\]?$/	{'topic'}
		case /^http/							{'uri'}
		default									{'text'}
	};

	match ($type : eq)
	{
		case('topic')	{
							$$item{text} = ($components[0] =~ /^\[?\[?([A-Za-z]+\d?\d?)\]?\]?$/) ? $1 : $components[0];
							$$item{text} = "[Topic] <button class='btn btn-info'>$$item{text}</button>"
						}
		case('uri')		{$$item{text} = "<a href = '" . escape_html($components[0]) . "' target = '_blank'>$text</a>"}
		case('text')	{$$item{text} = $token}
	}

	return Tree::DAG_Node -> new({name => $$item{text}, attributes => {id => ++$leaf_id, description => '', uri => $$item{text}} });

} # End of build_dag_item.

# --------------------------------------------------

sub build_dag_tree
{
	my($self, $daughter, $pad, $topic) = @_;
	my(@lines)		= split(/\n/, $$topic{text});
	@lines			= grep{length} map{s/^\s+//; s/:\s*$//; $_} @lines;
	my($index)		= -1;

	my(%inside, $item);
	my($leaf, $line, $line_count);
	my($module);
	my(%node_type, $note, $note_count);
	my(@pre_pre);
	my($see_also_root);
	my($token);

	$inside{pre_pre}	= false;
	$inside{see_also}	= false;
	$item				= {description => '', href => '', id => 0, text => '', uri => ''};

	while ($index < $#lines)
	{
		$index++;

		$line	= $lines[$index];
		$token	= ($line =~ /^o (.+)/) ? $1 : '';

		$self -> logger -> debug("Processing line $index: <$line>. token: $token");

		# If the topic is ChangeLog[12]:
		# $token ne '':
		# a. V 1.23 many times
		# Else it's a normal topic:
		# $token ne '':
		# a. See also
		# b. An acronym
		# Otherwise:
		# c. A description
		# d. A href
		# e. <pre>
		# f. </pre>

		if ($token =~ /See also/)
		{
			$inside{see_also}	= true;
			$see_also_root		= Tree::DAG_Node -> new({name => '&#8853; See also', attributes => {id => ++$leaf_id, description => '', uri => ''} });

			$daughter -> add_daughter($see_also_root);
		}
		elsif ($token)
		{
			$inside{see_also}	= false;
			$line_count			= 0;
			$module				= $token;
			$note_count			= 0;

			$self -> gather_statistics(\%node_type, $pad, $module, $topic);

			if (! $seen{$module} && ($$topic{title} ne 'Acronyms') )
			{
				$seen{$module} = $self -> insert_hashref('modules', {name => $module});
			}
		}
		elsif ($line =~ /<pre>/)
		{
			# Fix me. What happens if there are 2 sets of <pre>...</pre> within 1 topic?

			$inside{pre_pre} = true;
		}
		elsif ($line =~ m|</pre>|)
		{
			$inside{pre_pre} = false;
		}
		elsif ($inside{pre_pre})
		{
		}
		else
		{
			$line_count++;

			$token = ($line =~ /^- (.+)/) ? $1 : '';

			if ($inside{see_also})
			{
				# Fix me. References to topics can be forward references.

				$leaf = $self -> build_dag_item($item, $token);

				$see_also_root -> add_daughter($leaf);
			}
			elsif ( ($line_count == 1) && ($$topic{title} !~ /ChangeLog/) )
			{
				$$item{description} = $token;
			}
			elsif ( ($line_count == 2) && ($$topic{title} !~ /ChangeLog/) )
			{
				$$item{text}	= $token; # Module name.
				$leaf			= Tree::DAG_Node -> new({name => $module, attributes => {id => ++$leaf_id, description => $$item{description}, uri => $$item{text}} });

				$daughter -> add_daughter($leaf);
			}
			else
			{
				$note_count++;

				if ($note_count == 1)
				{
					$note = Tree::DAG_Node -> new({name => "&#8853; Notes for: $module", attributes => {id => ++$leaf_id, description => '', uri => ''} });

					$daughter -> add_daughter($note);
				}

				$leaf = $self -> build_dag_item($item, $token);

				$note -> add_daughter($leaf);
			}
		}
	}

} # End of build_dag_tree.

# -----------------------------------------------

sub build_pad
{
	my($self) = @_;

	$self -> logger -> debug("Entered Database.build_pad()");

	my($pad)			= {};
	$$pad{count}		= {};
	$$pad{count}{$_}	= 0 for (@{$self -> node_types});

	# Special case. See HTML.pm's build_html().

	my($packages_path)	= $self -> packages_path;
	$$pad{packages_id}	= `head -8 $packages_path | tail -1`;

	# Read all tables into the pad.

	for (@{$self -> table_names}) {$$pad{$_} = $self -> read_table($_) };

	$$pad{module_names} = {};

	for my $item (@{$$pad{modules} })
	{
		$$pad{module_names}{$$item{name} } = $item;
	}

	# Constants. Eg: encoding.
	# The constants table used to contain page_name=html/cpan.metacurator.tree.html.
	# Now we get the value from export.tree.pl & its parameter jstree_html_path.

	$$pad{$$_{name} } = $$_{value} for (@{$$pad{constants} });

	# MetaPackager.

	if ($self -> include_packages)
	{
		my($table_name) = $self -> read_metapackager_table($pad);

		$self -> logger -> info("Including metapackager table 'packages'");
		$self -> logger -> info("Size of cpan.metapackager.sqlite table '$table_name': $$pad{count}{$table_name}");
	}
	else
	{
		$self -> logger -> info("Excluding metapackager table 'packages'");
	}

	# Topics.
	# There is a db table called topics so we need another name for the hash
	# where the keys are the names of the topics and the values are db ids.
	# For useage, see $leaf_id in Export.pm.

	$$pad{topic_ids}	= {};
	$$pad{topic_names}	= {};

	for (@{$$pad{topics} })
	{
		$$pad{count}{topic}++;

		$$pad{topic_ids}{$$_{id} }		= $$_{title};
		$$pad{topic_names}{$$_{title} }	= $$_{id};
	}

	# Dates.
	# DateTime::Tiny does not handle time_zone.

	$_					= DateTime::Tiny -> now;
	$$pad{now}			= $_ -> as_string;
	$$pad{current_year}	= substr($$pad{now}, 0, 4);

	$self -> pad($pad);
	$self -> logger -> debug("Leaving Database.build_pad()");

	return $pad;

} # End of build_pad.

# -----------------------------------------------

sub build_tree
{
	my($self, $pad)	= @_;
	my($origin)		= shift @{$$pad{topics} }; # I.e.: {id => 1, parent_id => 1, text => 'Root', title => 'MetaCurator'}.
	$leaf_id		= 0;
	my(@regexps)	= $self -> get_special_names_regexps($pad);
	my($root)		= Tree::DAG_Node -> new({name => $$origin{title}, attributes => {id => $leaf_id, description => 'Root'} });

	my($daughter);

	for my $topic (@{$$pad{topics} })
	{
		# Skip FAQ|...|TiddlyWikis.
		# See data/cpan.metacurator.constants.csv.

		if ($$topic{title} =~ $regexps[0])
		{
			$self -> logger -> warn("Skipping paragraph: $1 [4: inside build_tree()]");

			next;
		}

		$daughter = Tree::DAG_Node -> new({name => $$topic{title}, attributes => {id => ++$leaf_id, description => 'Topic'} });

		$root -> add_daughter($daughter);

		$self -> build_dag_tree($daughter, $pad, $topic);
	}

	return $root;

} # End of build_tree.

# -----------------------------------------------

sub get_special_names_regexps
{
	my($self, $pad)		= @_;
	$$pad{constants}	= $self -> read_table('constants');

	my(@regexps);

	for my $row (@{$$pad{constants} })
	{
		# Resist the urge to sort the constants & make this a loop 0 .. 2. I could not get it to work.

		if ($$row{name} =~ /special_names_0/)
		{
			$regexps[0] = qr/($$row{value})/o;
		}
		elsif ($$row{name} =~ /special_names_1/)
		{
			$regexps[1] = qr/($$row{value})/o;
		}
		elsif ($$row{name} =~ /special_names_2/)
		{
			$regexps[2] = qr/($$row{value})/o;
		}
	}

	return @regexps;

} # End of get_special_names_regexps.

# -----------------------------------------------

sub get_table_column_names
{
	my($self, $discard_id, $table_name)	= @_;
	my($sth) = $self -> dbh -> prepare("PRAGMA table_info($table_name)");

	$sth -> execute;

	my($row);
	my(@column_names);

	while ($row = $sth -> fetchrow_hashref)
	{
		push @column_names, $$row{name} if (! $discard_id);
	}

	$sth -> finish;
	$self -> column_names(\@column_names);

} # End of get_table_column_names;

# -----------------------------------------------

sub init_db
{
	my($self)		= @_;
	my($config)		= $self -> config;

	my(%attributes)	=
	(
		AutoCommit 				=> $$config{AutoCommit},
		mysql_enable_utf8		=> $$config{mysql_enable_utf8},		# Ignored if not using MySQL.
		mysql_enable_utf8mb4	=> $$config{mysql_enable_utf8mb4},	# Ignored if not using MySQL.
		pg_enable_utf8			=> $$config{pg_enable_utf8},		# Ignored if not using Pg.
		RaiseError 				=> $$config{RaiseError},
		sqlite_unicode			=> $$config{sqlite_unicode},		# Ignored if not using SQLite.
	);

	my(@dsn)	= split('=', $$config{dsn});
	$dsn[1]	 	= File::Spec -> catfile($self -> home_path, $dsn[1]);
	$dsn[0]		= "$dsn[0]=$dsn[1]";

	$self -> dbh(DBI -> connect($dsn[0], $$config{username}, $$config{password}, \%attributes) );
	$self -> dbh -> do('PRAGMA foreign_keys = ON') if ($$config{dsn} =~ /SQLite/i);
	$self -> db(DBIx::Simple -> new($self -> dbh) );
	$self -> creator(DBIx::Admin::CreateTable -> new(dbh => $self -> dbh, verbose => 0)	);
	$self -> engine($self -> creator -> db_vendor =~ /(?:Mysql)/i ? 'engine=innodb' : '');
	$self -> time_option($self -> creator -> db_vendor =~ /(?:MySQL|Postgres)/i ? '(0) without time zone' : '');
	$self -> logger -> info("Database.init_db(). Connected to $dsn[0]");

} # End of init_db.

# -----------------------------------------------

sub insert_hashref
{
	my($self, $table_name, $hashref) = @_;

	$self -> db -> insert($table_name, {map{($_ => $$hashref{$_})} keys %$hashref})
		|| die $self -> db -> error;

	return $self -> db -> last_insert_id(undef, undef, $table_name, undef);

} # End of insert_hashref.

# -----------------------------------------------

sub init_metapackager_db
{
	my($self)		= @_;
	my($config)		= $self -> metapackager_config;

	my(%attributes)	=
	(
		AutoCommit 				=> $$config{AutoCommit},
		mysql_enable_utf8		=> $$config{mysql_enable_utf8},		# Ignored if not using MySQL.
		mysql_enable_utf8mb4	=> $$config{mysql_enable_utf8mb4},	# Ignored if not using MySQL.
		pg_enable_utf8			=> $$config{pg_enable_utf8},		# Ignored if not using Pg.
		RaiseError 				=> $$config{RaiseError},
		sqlite_unicode			=> $$config{sqlite_unicode},		# Ignored if not using SQLite.
	);

	my(@dsn)	= split('=', $$config{dsn});
	$dsn[1]	 	= File::Spec -> catfile($dsn[1]);
	$dsn[0]		= "$dsn[0]=$dsn[1]";

	$self -> metapackager_dbh(DBI -> connect($dsn[0], $$config{username}, $$config{password}, \%attributes) );
	$self -> metapackager_dbh -> do('PRAGMA foreign_keys = ON') if ($$config{dsn} =~ /SQLite/i);
	$self -> metapackager_db(DBIx::Simple -> new($self -> metapackager_dbh) );
	$self -> logger -> info("Database.init_metapackager_db(). Connected to $dsn[0]");

} # End of init_metapackager_db.

# -----------------------------------------------

sub populate_modules_table
{
	my($self, $module_names)	= @_;
	my($table_name)				= 'modules';
	my($record_count)			= 0;
	my($record)					= {};

	for (sort keys %$module_names)
	{
		$record_count++;

		$$record{name} = $_;

		$self -> insert_hashref($table_name, $record);
	}

	$self -> logger -> info("Populated '$table_name'. Record count: $record_count");

}	# End of populate_modules_table.

# -----------------------------------------------

sub read_csv_file
{
	my($self, $path) = @_;

	my($csv) = Text::CSV::Encoded -> new
	({
		allow_whitespace	=> 1,
		encoding_in			=> 'utf-8',
		strict				=> 1,
	});

	open(my $io, '<', $path) || die "Can't open($path): $!\n";

	my(@column_names)	= $csv -> column_names($csv -> getline($io) );
	my($count)			= 0;

	my(@records);

	for my $item (@{$csv -> getline_hr_all($io) })
	{
		$count++;

		push @records, $$item{$column_names[0]};
	}

	close $io;

	$self -> logger -> info("Read 1 heading + $count records from '$path'");

	return [@records];

} # End of read_csv_file.

# --------------------------------------------------

sub read_metapackager_table
{
	my($self, $pad)	= @_;

	$self -> init_metapackager_config;
	$self -> init_metapackager_db;

	# Return an arrayref of hashrefs.

	my($table_name)					= 'packages';
	my($sql)						= "select * from $table_name";
	my($set)						= $self -> metapackager_db -> query($sql) || die $self -> metapackager_db -> error;
	$set							= [$set -> hashes];
	$$pad{count}{$table_name}		= $#$set + 1;
	$$pad{$table_name}				= {};
	$$pad{$table_name}{$$_{name} }	= $$_{id} for (@$set);

	$self -> metapackager_dbh -> disconnect;

	return $table_name;

} # End of read_metapackager_table.

# --------------------------------------------------

sub read_1_record
{
	my($self, $table_name, $id) = @_;
	my($sql)	= "select * from $table_name where id = $id";
	my($set)	= $self -> db -> query($sql) || die $self -> db -> error;

	# Return a hashref.

	return ${$set -> hashes}[0];

} # End of read_1_record.

# --------------------------------------------------

sub read_table
{
	my($self, $table_name)	= @_;
	my($sql)				= "select * from $table_name";
	my($set)				= $self -> db -> query($sql) || die $self -> db -> error;

	# Return an arrayref of hashrefs.

	return [$set -> hashes];

} # End of read_table.

# --------------------------------------------------

sub read_tiddlers_file
{
	my($self) = @_;

	$self -> init_config;
	$self -> init_db;

	my($file_name)	= File::Spec -> catfile($self -> home_path, $self -> tiddlers_path);
	my($data)		= join('', read_lines($file_name, 'UTF-8') );

	return from_json $data;

} # End of read_tiddlers_file.

# --------------------------------------------------

sub update_table
{
	my($self, $table_name, $id, $columns)	= @_;
	my($sql)	= "update $table_name set $columns where id = $id";
	my($set)	= $self -> db -> query($sql) || die $self -> db -> error;

	return $set;

} # End of update_table.

# --------------------------------------------------

1;

=pod

=head1 NAME

CPAN::MetaCurator::Database - Manage the cpan.metacurator.sqlite database

=head1 Machine-Readable Change Log

The file Changes was converted into Changelog.ini by L<Module::Metadata::Changes>.

=head1 Version Numbers

Version numbers < 1.00 represent development versions. From 1.00 up, they are production versions.

=head1 Support

Email the author.

=head1 Author

L<CPAN::MetaCurator> was written by Ron Savage I<E<lt>ron@savage.net.auE<gt>> in 2025.

My homepage: L<https://savage.net.au/>.

=head1 Copyright

Australian copyright (c) 2025, Ron Savage.

	All Programs of mine are 'OSI Certified Open Source Software';
	you can redistribute them and/or modify them under the terms of
	The Perl License, a copy of which is available at:
	http://dev.perl.org/licenses/

=cut
