# Copyright (c) 2024-2026 Philipp Schafft

# licensed under Artistic License 2.0 (see LICENSE file)

# ABSTRACT: Work with Tag databases

package Data::TagDB::Migration;

use v5.10;
use strict;
use warnings;

use Scalar::Util qw(weaken);
use Carp;

use Data::TagDB;

use parent 'Data::TagDB::WeakBaseObject';

use constant RE_UUID => qr/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;

use constant {
    FORMAT_TAGPOOL_SOURCE_FORMAT => 'e5da6a39-46d5-48a9-b174-5c26008e208e',
    FORMAT_TAGPOOL_TAGLIST_V1    => 'afdb46f2-e13f-4419-80d7-c4b956ed85fa',

    FEATURE_MODERN_LIMITED       => 'f06c2226-b33e-48f2-9085-cd906a3dcee0',
    FEATURE_HYBRID               => '5a1895b8-61f1-4ce1-a44f-1a239b7d9de7',
};

our $VERSION = v0.18.03;

my %table_defs = (
    SQLite => {
        tag      => 'CREATE TABLE IF NOT EXISTS tag (id INTEGER NOT NULL UNIQUE PRIMARY KEY AUTOINCREMENT);',
        metadata => 'CREATE TABLE IF NOT EXISTS metadata (tag INTEGER NOT NULL REFERENCES tag(id), relation INTEGER NOT NULL REFERENCES tag(id), context INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, type INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, encoding INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, data BLOB, UNIQUE(tag, relation, context, type, encoding, data));',
        relation => 'CREATE TABLE IF NOT EXISTS relation (tag INTEGER NOT NULL REFERENCES tag(id), relation INTEGER NOT NULL REFERENCES tag(id), context INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, related INTEGER NOT NULL REFERENCES tag(id), filter INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, UNIQUE(tag, relation, context, related, filter));',
    },
    Pg => {
        tag      => 'CREATE TABLE IF NOT EXISTS tag (id SERIAL UNIQUE PRIMARY KEY);',
        metadata => 'CREATE TABLE IF NOT EXISTS metadata (tag INTEGER NOT NULL REFERENCES tag(id), relation INTEGER NOT NULL REFERENCES tag(id), context INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, type INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, encoding INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, data BYTEA, UNIQUE(tag, relation, context, type, encoding, data));',
    },
    _default => {
        hint     => 'CREATE TABLE IF NOT EXISTS hint (name VARCHAR(32) NOT NULL UNIQUE PRIMARY KEY, tag INTEGER NOT NULL REFERENCES tag(id));',
        relation => 'CREATE TABLE IF NOT EXISTS relation (tag INTEGER NOT NULL REFERENCES tag(id), relation INTEGER NOT NULL REFERENCES tag(id), context INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, related INTEGER NOT NULL REFERENCES tag(id), filter INTEGER NOT NULL REFERENCES tag(id) DEFAULT 0, UNIQUE(tag, relation, context, related, filter));',
    },
);

my %extra_sql = (
    SQLite => {
        insert_hint     => 'INSERT OR IGNORE INTO hint (name,tag) VALUES (?,?)',
        insert_tag      => 'INSERT INTO tag DEFAULT VALUES',
        insert_metadata => 'INSERT OR IGNORE INTO metadata (tag,relation,context,type,encoding,data) VALUES (?,?,0,?,0,?)',
    },
    Pg => {
        insert_hint     => 'INSERT INTO hint (name,tag) VALUES (?,?) ON CONFLICT DO NOTHING',
        insert_tag      => 'INSERT INTO tag DEFAULT VALUES RETURNING id',
        insert_metadata => 'INSERT INTO metadata (tag,relation,context,type,encoding,data) VALUES (?,?,0,?,0,?) ON CONFLICT DO NOTHING',
    },
);

my %indices = (
    _all => [
        [tag      => qw(id)],
        [hint     => qw(name)],
        [metadata => qw(tag)],
        [metadata => qw(tag relation)],
        [metadata => qw(data)],
        [relation => qw(tag)],
        [relation => qw(tag relation)],
        [relation => qw(related)],
    ],
    SQLite => [
        [metadata => 'data COLLATE NOCASE']
    ],
);

my %indispensable = (
    'also-shares-identifier'    => 'ddd60c5c-2934-404f-8f2d-fcb4da88b633',
    'uuid'                      => '8be115d2-dc2f-4a98-91e1-a6e3075cbc31',
);

my %hints = map {$_ => $_ =~ tr/_/-/r} (
    qw(also_shares_identifier tagname uuid uri oid wikidata_identifier small_identifier),  # recommend
    qw(important no_direct has_type owned_by implies flagged_as using_namespace for_type), # friendly
);

my %simple_relations = (
    'tag-type'          => '7f265548-81dc-4280-9550-1bd0aa4bf748',
    'tag-owner'         => '0ad7f760-8ee7-4367-97f2-ada06864325e',
    'tag-implies'       => 'e48cd5c6-83d7-411e-9640-cb370f3502fc',
    'tag-suggests'      => '56388bfe-39cd-4ea6-8224-f36a2a0b92ef', # filterless form only!
    'tag-replaced-by'   => 'd6e028d4-279e-453e-a7a3-16646bf091f7',
    'tag-generated-by'  => '8efbc13b-47e5-4d92-a960-bd9a2efa9ccb',
    'tag-links'         => 'd926eb95-6984-415f-8892-233c13491931',
);

my %simple_metadata = (
    'tag-description'       => 'ca33b058-b4ce-4059-9f0b-61ca0fd39c35',
    'tag-generator-request' => 'ab573786-73bc-4f5c-9b03-24ef8a70ae45',
    'tag-description-uri'   => '0a5e125d-d863-4013-b961-648205c2c460',
);

my %simple_flags = (
    'tag-mark-important'    => 'e6135f02-28c1-4973-986c-ab7a6421c0a0',
    'tag-remove'            => '34d5124b-7f47-4ddd-ab02-560396acee56',
    'tag-mark-no-direct'    => '05648b38-e73c-485c-b536-286ce0918193',
);



sub upgrade {
    my ($self) = @_;
    $self->_create_tables;
    $self->_create_indices;
    $self->_create_hints_indispensable;
    $self->_create_hints;
}


sub create {
    my ($pkg, $first, @rest) = @_;
    my Data::TagDB $db;
    my __PACKAGE__ $self;
    my DBI $dbh;

    if (scalar(@rest) == 0 && eval { $first->can('prepare'); }) {
        $dbh = $first;
    } else {
        $dbh = DBI->connect($first, @rest) or croak 'Cannot connect to database';
    }

    $dbh->begin_work;

    $self = $pkg->_new(dbh => $dbh);

    $self->_create_tables;
    $self->_create_tag_null;
    $self->_create_hints_indispensable;

    $db = Data::TagDB->new($dbh);

    $self->{db} = $db;
    weaken($self->{db});

    $self->upgrade;

    $dbh->commit;

    return $db;
}


sub create_memory_database {
    my ($pkg, %opts) = @_;
    my Data::TagDB $db = $pkg->create('dbi:SQLite:dbname=:memory:', undef, undef);
    my $include = delete $opts{include};

    croak 'Stray options passed' if scalar keys %opts;

    if (defined $include) {
        my $migration = $db->migration;
        $include = [$include] unless ref($include) eq 'ARRAY';
        $db->in_transaction(rw => sub {
                $migration->include(@{$include});
            });
    }

    return $db;
}


sub db {
    my ($self) = @_;
    return $self->{db};
}


sub dbh {
    my ($self) = @_;
    return $self->{dbh};
}


sub include {
    my ($self, @sources) = @_;
    my $cache = $self->db->create_cache;
    my Data::TagDB $db = $self->db;
    my Data::TagDB::WellKnown $wk = $db->wk;

    $cache->add(
        $wk->also_shares_identifier(1),
        $wk->uuid(1),
        $wk->tagname(1),
    );

    foreach my $entry (@sources) {
        my $source;

        $entry = {source => $entry} unless ref $entry;
        $source = $entry->{source};

        if ($source eq 'Data::TagDB::WellKnown') {
            my Data::TagDB::Tag $asi = $wk->also_shares_identifier(1);
            my Data::TagDB::Tag $tagname = $wk->tagname(1);
            my Data::TagDB::Tag $sid = $wk->small_identifier(1);
            my Data::TagDB::Tag $default_type = $wk->default_type(1);
            my Data::TagDB::Tag $default_encoding = $wk->default_encoding(1);
            my Data::TagDB::Tag $sirtx_logical = $wk->sirtx_logical(1);
            foreach my $name ($wk->_list) {
                my Data::TagDB::Tag $tag = $wk->_call($name, 1);
                my $info = $wk->_info($name);
                $db->create_metadata(tag => $tag, relation => $asi, type => $tagname,       data_raw => $info->{tagname}) if defined $info->{tagname};
                $db->create_metadata(tag => $tag, relation => $asi, type => $sid,           data_raw => $info->{sid})     if defined $info->{sid};
                $db->create_metadata(tag => $tag, relation => $asi, type => $sirtx_logical, data_raw => $info->{logical}) if defined $info->{logical};
                $db->create_relation(tag => $tag, relation => $default_type,     related => $wk->_call($info->{default_type},     1)) if defined $info->{default_type};
                $db->create_relation(tag => $tag, relation => $default_encoding, related => $wk->_call($info->{default_encoding}, 1)) if defined $info->{default_encoding};
            }
        } elsif ($source eq 'Data::URIID') {
            require Data::URIID;
            my Data::TagDB::Tag $uuid = $wk->uuid(1);
            my $extractor = Data::URIID->new;

            foreach my $class (qw(service type action)) {
                foreach my $ise ($extractor->known($class)) {
                    if ($ise =~ RE_UUID) {
                        $db->create_tag([$uuid => $ise]);
                    }
                }
            }
        } elsif ($source eq 'Data::Identifier') {
            require Data::Identifier;
            my Data::TagDB::Tag $uuid = $wk->uuid(1);
            my Data::TagDB::Tag $sid = $wk->small_identifier(1);
            foreach my $identifier (Data::Identifier->known('wellknown')) {
                my $identifier_sid = eval {$identifier->sid}; # sids in Data::Identifier are accurate (but may be undef).
                $db->create_tag([
                        $uuid => $identifier->uuid,
                        defined($identifier_sid) ? ($sid => $identifier_sid) : (),
                        ]);
            }
        } elsif (($source =~ /::/ || $source =~ /^[A-Z]/) && $source !~ /=/) {
            if ($source->isa('Data::Identifier::Interface::Known')) {
                $self->include({source => 'object', object => [$source->known(':all', as => 'Data::Identifier', skip_invalid => 1)]});
            } elsif ($source->isa('Data::TagDB::Interface::Includeable')) {
                $source->include($self);
            } elsif ($source->isa('Data::TagDB::Interface::Plugin')) {
                # no-op
            } else {
                croak 'Package ('.$source.') does not support loading tags from';
            }
        } elsif ($source eq 'object') {
            require Data::Identifier;
            my $objects = $entry->{object};
            my Data::TagDB::Tag $asi = $wk->also_shares_identifier(1);
            my Data::TagDB::Tag $tagname = $wk->tagname(1);
            my Data::TagDB::Tag $uuid = $wk->uuid(1);
            my %types;

            $objects = [$objects] unless ref($objects) eq 'ARRAY';

            foreach my $object (grep {defined} @{$objects}) {
                my $identifier = Data::Identifier->new(from => $object);
                my $as_uuid = $identifier->uuid(default => undef);
                my $type = $identifier->type;
                my Data::TagDB::Tag $tag;

                $types{$type->uuid} //= do { $db->create_tag($type) };

                if (defined $as_uuid) {
                    $tag = $db->create_tag([$uuid => $as_uuid], $identifier);
                } else {
                    $tag = $db->create_tag($identifier);
                }

                foreach my $data ($identifier->tagname(default => [], no_defaults => 1, list => 1)) {
                    $db->create_metadata(tag => $tag, relation => $asi, type => $tagname, data_raw => $data);
                }
            }
        } elsif ($source eq 'file') {
            $self->_ingest_file($entry->{handle} // $entry->{filename}, %{$entry});
        } elsif ($source eq 'directory') {
            $self->_ingest_directory($entry->{filename}, %{$entry});
        } else {
            croak 'Invalid datasource: '.$source;
        }
    }
}

# ---- Private helpers ----

sub _new {
    my ($pkg, %opts) = @_;

    $opts{dbh} //= $opts{db}->dbh;

    return $pkg->SUPER::_new(%opts);
}

sub _DBI_name {
    my ($self) = @_;
    return $self->{_DBI_name} //= $self->{dbh}{Driver}{Name}
}

sub _prepare_extra {
    my ($self, $query) = @_;
    return $self->{dbh}->prepare($extra_sql{$self->_DBI_name}{$query});
}

sub _create_table {
    my ($self, $name) = @_;
    my $query = $self->dbh->prepare($table_defs{$self->_DBI_name}{$name} // $table_defs{_default}{$name});
    $query->execute;
    $query->finish;
}

sub _create_tables {
    my ($self) = @_;

    $self->_create_table($_) foreach qw(tag hint metadata relation);
}

sub _create_tag_null {
    my ($self) = @_;
    my DBI $dbh = $self->dbh;
    my $query = $dbh->prepare('INSERT INTO tag (id) VALUES (0);');
    $query->execute;
    $query->finish;
}

sub _last_insert_id {
    my ($self, $query) = @_;
    my $dbi_name = $self->_DBI_name;

    if ($dbi_name eq 'Pg') {
        my $row = $query->fetchrow_arrayref;
        return $row->[0];
    }

    # Default:
    return $query->last_insert_id;
}

sub _create_hints_indispensable {
    my ($self) = @_;
    my DBI $dbh = $self->dbh;
    my %ids;

    # This loop is not efficient. However we only run it once per database. So no problem.

    foreach my $name (keys %indispensable) {
        my $query = $dbh->prepare('SELECT tag FROM hint WHERE name = ?');
        my $row;
        my $dbid;

        $query->execute($name);
        $row = $query->fetchrow_arrayref;
        $query->finish;

        if (defined($row) && defined($row->[0]) && $row->[0] > 0) {
            $ids{$name} = $row->[0];
            next;
        }

        $query = $self->_prepare_extra('insert_tag');
        $query->execute;
        $dbid = $self->_last_insert_id($query);
        $query->finish;

        $query = $self->_prepare_extra('insert_hint');
        $query->execute($name, $dbid);
        $query->finish;

        $ids{$name} = $dbid;
    }

    {
        my $query = $self->_prepare_extra('insert_metadata');
        foreach my $name (keys %indispensable) {
            my $dbid = $ids{$name};
            my $uuid = $indispensable{$name};

            $query->execute($dbid, $ids{'also-shares-identifier'}, $ids{uuid}, $uuid);
            $query->finish;
        }
    }
}

# This requies the database being fully up, so we have a $self->db.
sub _create_hints {
    my ($self) = @_;
    my Data::TagDB $db = $self->db;
    my Data::TagDB::WellKnown $wk = $db->wk;
    my $query = $self->_prepare_extra('insert_hint');

    foreach my $name (keys %hints) {
        my Data::TagDB::Tag $tag = $wk->_call($name, 1);
        $query->execute($hints{$name}, $tag->dbid);
        $query->finish;
    }
}

sub _create_index {
    my ($self, $table, @fields) = @_;
    my DBI $dbh = $self->dbh;
    my $query;

    die 'Bad parameters' unless scalar @fields;

    $query = $dbh->prepare('CREATE INDEX IF NOT EXISTS '.$table.'_'.join('_', map {s/\s/_/gr} @fields).' ON '.$table.' ('.join(',', @fields).');');
    $query->execute;
    $query->finish;
}

sub _create_indices {
    my ($self) = @_;
    foreach my $type ('_all', $self->_DBI_name) {
        $self->_create_index(@{$_}) foreach @{$indices{$type}//$indices{_default}//[]};
    }
}

sub _ingest_file {
    my ($self, $from, %opts) = @_;
    my $filetype = $opts{filetype} // 'valuefile';

    if ($filetype eq 'valuefile') {
        $self->_ingest_file_valuefile($from, %opts);
    } elsif ($filetype eq 'translations-tsv') {
        $self->_ingest_file_translations_tsv($from, %opts);
    } elsif ($filetype eq 'rgb.txt') {
        $self->_ingest_file_rgb_txt($from, %opts);
    } else {
        croak 'Invalid format';
    }
}

sub _ingest_file_valuefile {
    require File::ValueFile::Simple::Reader;
    require Data::Identifier;

    my ($self, $from, %opts) = @_;
    my Data::TagDB $db = $self->db;
    my Data::TagDB::WellKnown $wk = $db->wk;
    my Data::TagDB::Tag $tag_uuid = $wk->uuid(1);
    my $reader = File::ValueFile::Simple::Reader->new(
        $from,
        supported_formats => [FORMAT_TAGPOOL_SOURCE_FORMAT, FORMAT_TAGPOOL_TAGLIST_V1],
        supported_features => [FEATURE_MODERN_LIMITED, FEATURE_HYBRID],
    );
    my $format;
    my %tagcache;
    my $taglist;

    if (defined($format = $opts{subformat})) {
        $format = $format->ise if ref $format;
    }

    # XXX: Super experimental. NOT part of public API!
    if (defined $opts{taglist}) {
        $taglist = Data::Identifier->new(from => $opts{taglist});
        $taglist = $db->create_tag($taglist);
    }

    $reader->read_to_cb(sub {
            my ($reader, @line) = @_;
            $format //= eval{$reader->format->ise} // FORMAT_TAGPOOL_SOURCE_FORMAT;
            unless (defined($format)) {
                croak 'Undefined format';
            }

            if ($format eq FORMAT_TAGPOOL_SOURCE_FORMAT) {
                my ($command, $ise, @args) = @line;

                return unless scalar(@line); # ignore blank lines

                croak 'Bad input: no command or tag' unless defined($command) && (defined($ise) || $command =~ /^source-/);

                if ($command eq 'tag-ise') {
                    my @ids = map {$db->tag_by_id($_->type) => $_->id} map {Data::Identifier->new(ise => $_)} $ise, @args;
                    $db->create_tag(\@ids);
                } elsif ($command eq 'tag-metadata' && scalar(@args) == 5) {
                    my @tags = map {defined($_) ? $db->create_tag(Data::Identifier->new(ise => $_)) : undef} $ise, @args[0..3];
                    $db->create_metadata(
                        tag         => $tags[0],
                        relation    => $tags[1],
                        context     => $tags[2],
                        type        => $tags[3],
                        encoding    => $tags[4],
                        data_raw    => $args[-1],
                    );
                } elsif ($command eq 'tag-relation' && scalar(@args) >= 2 && scalar(@args) <= 4) {
                    my @tags = map {defined($_) ? $db->create_tag(Data::Identifier->new(ise => $_)) : undef} $ise, @args;
                    $db->create_relation(
                        tag         => $tags[0],
                        relation    => $tags[1],
                        related     => $tags[2],
                        context     => $tags[3],
                        filter      => $tags[4],
                    );
                } elsif ($command eq 'tag') {
                    $db->create_tag(Data::Identifier->new(ise => $ise), [map {$wk->tagname(1) => $_} @args]);
                } elsif (defined($simple_relations{$command}) && scalar(@args) == 1) {
                    my Data::TagDB::Tag $relation = $tagcache{$simple_relations{$command}} //= $db->create_tag([$tag_uuid => $simple_relations{$command}]);
                    my Data::TagDB::Tag $tag      = $db->create_tag(Data::Identifier->new(ise => $ise));
                    my Data::TagDB::Tag $related  = $db->create_tag(Data::Identifier->new(ise => $args[0]));
                    $db->create_relation(
                        tag         => $tag,
                        relation    => $relation,
                        related     => $related,
                    );
                } elsif (defined($simple_metadata{$command}) && scalar(@args) == 1) {
                    my Data::TagDB::Tag $relation = $tagcache{$simple_metadata{$command}} //= $db->create_tag([$tag_uuid => $simple_metadata{$command}]);
                    my Data::TagDB::Tag $tag      = $db->create_tag(Data::Identifier->new(ise => $ise));
                    $db->create_metadata(
                        tag         => $tag,
                        relation    => $relation,
                        data_raw    => $args[-1],
                    );
                } elsif (defined($simple_flags{$command}) && scalar(@args) == 0) {
                    my Data::TagDB::Tag $related  = $tagcache{$simple_flags{$command}} //= $db->create_tag([$tag_uuid => $simple_flags{$command}]);
                    my Data::TagDB::Tag $relation = $wk->flagged_as(1);
                    my Data::TagDB::Tag $tag      = $db->create_tag(Data::Identifier->new(ise => $ise));
                    $db->create_relation(
                        tag         => $tag,
                        relation    => $relation,
                        related     => $related,
                    );
                } elsif ($command =~ /^source-default-(?:mark-(?:important|no-direct)|type|owner|implies)$/ ||
                    $command eq 'tag-generator' ||
                    $command eq 'tag-generator-hint' ||
                    $command eq 'tag-suggests' ||
                    $command eq 'tag-implies' ||
                    $command eq 'tag-oid' ||
                    $command eq 'tag-description-image-uri') {
                    croak 'Known but unsupported command on import: '.$command unless $opts{skip_unsupported};
                } else {
                    croak 'Unknown command: '.$command unless $opts{skip_unknown};
                }
            } elsif ($format eq FORMAT_TAGPOOL_TAGLIST_V1) {
                my ($command, $ise, @args) = @line;

                return unless scalar(@line); # ignore blank lines

                croak 'Bad input: no command or tag' unless defined($command) && defined($ise);
                croak 'Bad input: extra arguments' if scalar(@args);

                if ($command eq 'tag') {
                    my @ids = map {$db->tag_by_id($_->type) => $_->id} map {Data::Identifier->new(ise => $_)} $ise;
                    my $tag = $db->create_tag(\@ids);
                    if (defined $taglist) {
                        $db->create_relation(tag => $taglist, relation => $wk->also_list_contains_also(1), related => $tag);
                    }
                } elsif ($command eq 'taglist') {
                    my @ids = map {$db->tag_by_id($_->type) => $_->id} map {Data::Identifier->new(ise => $_)} $ise;
                    $taglist = $db->create_tag(\@ids);
                    $db->create_relation(tag => $taglist, relation => $wk->also_has_role(1), related => $wk->specific_taglist(1));
                } else {
                    croak 'Unknown command: '.$command unless $opts{skip_unknown};
                }
            } else {
                croak 'Unsupported format: '.$format;
            }
        });
}

sub _ingest_file_translations_tsv {
    require Data::Identifier;
    require Data::Identifier::Generate;

    my ($self, $from, %opts) = @_;
    my Data::TagDB $db = $self->db;
    my Data::TagDB::WellKnown $wk = $db->wk;
    my $conf_type = Data::Identifier->new(uuid => '368bd051-efc3-469a-ae56-f6122b173890');
    my $conf_ns   = Data::Identifier->new(uuid => 'fef6ec61-6901-4d67-b93f-96ac92a90bb0');
    my %types = (
        'text-fragment' => $db->create_tag(Data::Identifier->new(uuid => '6085f87e-4797-4bb2-b23d-85ff7edc1da0')),
        'text-tooltip'  => $db->create_tag(Data::Identifier->new(uuid => '4dbd526c-55c8-48de-bbd4-93a60dafe082')),
    );
    my %languages;
    $types{text}    = $types{'text-fragment'}; # Alias
    $types{tooltip} = $types{'text-tooltip'};  # Alias

    if (!ref $from) {
        open(my $fh, '<:utf8', $from) or die $!;
        $from = $fh;
    }

    while (defined(my $line = $from->getline)) {
        if ($line =~ /^\!type\s+([0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})\r?\n?\z/) {
            $conf_type =  Data::Identifier->new(uuid => $1);
        } elsif ($line =~ /^\!namespace\s+([0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})\r?\n?\z/) {
            $conf_ns =  Data::Identifier->new(uuid => $1);
        } else {
            my ($key, $type, $language, $text) = $line =~ /^(\S+)\s+([0-9a-z-]+)\s+([0-9a-zA-Z-]+)\s+(.+)\r?\n?\z/ or next;

            # Normalise input:
            $key =~ tr/-/_/;
            $_ = lc for $key, $type, $language;

            $type = $types{$type};
            $conf_type = $db->create_tag($conf_type) unless $conf_type->isa('Data::TagDB::Tag');
            $key = $db->create_tag(Data::Identifier::Generate->generic(namespace => $conf_ns, input => $key), [$conf_type => $key]);
            $language = $languages{$language} //= $db->create_tag(Data::Identifier::Generate->language($language));

            $db->create_metadata(tag => $key, relation => $type, context => $language, data_raw => $text);
        }
    }
}

sub _ingest_file_rgb_txt {
    my ($self, $from, %opts) = @_;
    my Data::TagDB $db = $self->db;
    my Data::TagDB::WellKnown $wk = $db->wk;
    my Data::TagDB::Factory $factory = $db->factory;
    my Data::TagDB::Tag $asi = $wk->also_shares_identifier(1);
    my Data::TagDB::Tag $x11_colour_name = $wk->x11_colour_name(1);

    if (!ref $from) {
        open(my $fh, '<:utf8', $from) or die $!;
        $from = $fh;
    }

    if (defined(my $line = $from->getline)) {
        croak 'Invalid file' unless $line =~ /^! \$Xorg: rgb\.txt,v /;
    }

    while (defined(my $line = $from->getline)) {
        my ($r, $g, $b, $name) = $line =~ /^\s*([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+(\S.*\S)$/ or next;
        my $rgb = sprintf('#%02x%02x%02x', $r, $g, $b);
        my $tag = $factory->create_colour($rgb);
        $db->create_metadata(tag => $tag, relation => $asi, type => $x11_colour_name, data_raw => $name);
    }
}

sub _ingest_directory {
    my ($self, $from, %opts) = @_;

    require File::Spec;

    opendir(my $dir, $from) or die $!;
    foreach my $entry (sort readdir($dir)) {
        my $full = File::Spec->catfile($from, $entry);

        next if $entry =~ /^\./;

        if (-d $full) {
            next unless $entry =~ /^[0-9]{2}-/ || $entry =~ /\.d\z/;
            $self->_ingest_directory($full, %opts);
        } else {
            next unless $entry =~ /^[0-9]{2}-/ || $entry =~ /\.vf\z/ || $entry =~ /\.tsv\z/;
            $self->_ingest_file($full, %opts);
        }
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Data::TagDB::Migration - Work with Tag databases

=head1 VERSION

version v0.18.03

=head1 SYNOPSIS

    use Data::TagDB;

    my Data::TagDB $db = Data::TagDB->new(...);
    $db->migration->upgrade;

    use Data::TagDB::Migration;
    my Data::TagDB $db = Data::TagDB::Migration->create(...);

Create with or upgrade database to current schema.

=head1 METHODS

=head2 upgrade

    $db->migration->upgrade;

Upgrade database to current schema.
Also ensures all required base objects are present.

=head2 create

    my Data::TagDB $db = Data::TagDB::Migration->create(...);

Creates a database and returns an handle to it.
This function takes the same arguments as L<Data::TagDB/new>.

=head2 create_memory_database

    my Data::TagDB $db = Data::TagDB::Migration->create_memory_database(%opts);

(since v0.16)

Creates a in-memory database and returns an handle to it.

This is specifically useful for testing.

The following, all optional, options are supported:

=over

=item C<include>

A single value or an arrayref of values that are passed to L</include>.
This can be used to easily populate the database.

=back

=head2 db

    my Data::TagDB $db = $migration->db;

Returns the current L<Data::TagDB> object.

=head2 dbh

    my $dbh = $migration->dbh;

Returns the current L<DBI> connection.

=head2 include

    $migration->include(...);
    # e.g:
    $migration->include('Data::TagDB::WellKnown', ...);
    # same as:
    $migration->include({source => 'Data::TagDB::WellKnown'}, ...);
    # or:
    $migration->include({source => 'xxx', %opts}, ...);
    # e.g.:
    $migration->include({source => 'file', filename => 'xxx'}, ...);

Includes data from a given source.

Currently supported sources:
L<Data::TagDB::WellKnown>,
L<Data::URIID>,
L<Data::Identifier>,
any package implementing L<Data::Identifier::Interface::Known>,
any package implementing L<Data::TagDB::Interface::Plugin>,
C<file>, C<directory>, and C<object> (since v0.18.01).

B<Note:>
This function should be called inside a transaction (see L<Data::TagDB/begin_work>).
Runing this inside a transaction will result in a speedup often ranging between 10 and 100 times.
It is safe to mix this function with any other function within a single transaction.

B<Note:>
If a module is used as a source that module needs to be loaded using L<perlfunc/use> or L<perlfunc/require> first.
Future versions might relax this rule.

If the source is C<file> the following options are supported:

=over

=item C<filename>

The name of the file to read.
Required if C<handle> is not given.

=item C<filetype>

One of C<valuefile>, C<rgb.txt> (since v0.18.01), or C<translations-tsv>.

As of v0.14 the default is C<valuefile>. Future versions may try to guess the type if it is not given.

=item C<subformat>

(since v0.18.01)

A subformat specific to C<filetype>.

For C<valuefile> this is the ISE of the format given in the C<!!ValueFile>-line.

=item C<handle>

The handle to read from. Must allow seeking.
Required if C<filename> is not given.

=item C<skip_unsupported>

Skip known but unsupported directives. Which directives are supported depend on the format being read.

=back

The C<directory> source supports the same options as the C<file> source but C<handle>.
It will recursivly search the directory for usable files.
Files not matching the standard format will be skipped.

For the I<tagpool-source-format> the following directives are supported:

If the source is C<object> any object can be passed via the option C<object> that can be used as input to C<from> of L<Data::Identifier/new>.
Multiple objects can be passed by passing them in an arrayref.

=over

=item Modern

C<tag-ise>,
C<tag-metadata>,
C<tag-relation>.

=item Legacy

C<tag>,
C<tag-type>,
C<tag-owner>,
C<tag-implies> (only non-filter form),
C<tag-suggests> (only non-filter form),
C<tag-replaced-by>,
C<tag-generated-by>,
C<tag-links>,
C<tag-description>,
C<tag-generator-request>,
C<tag-description-uri>,
C<tag-mark-important>,
C<tag-remove>,
C<tag-mark-no-direct>.

=item Known but unsupported

C<source-default-mark-important>,
C<source-default-mark-no-direct>,
C<source-default-type>,
C<source-default-owner>,
C<source-default-implies>,
C<tag-oid>,
C<tag-generator>,
C<tag-generator-hint>.

=back

=head1 AUTHOR

Philipp Schafft <lion@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2024-2026 by Philipp Schafft <lion@cpan.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
