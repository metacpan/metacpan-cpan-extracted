package CPAN::InGit;

our $VERSION = '0.012'; # VERSION
# ABSTRACT: Manage custom CPAN trees to pin versions for your projects

BEGIN {
   # Don't actually need SSLeay here, but if it loads after Git::Raw it can
   # trigger a segfault per https://github.com/jacquesg/p5-Git-Raw/issues/231
   # and the only workaround is to make sure Net::SSLeay loads first.
   eval 'require Net::SSLeay';
   # Once Git::Raw is fixed upstream, this can go away.
}
use Git::Raw::Repository;
use Archive::Tar;
use Archive::Tar::Constant; # for constants to be avilable at compile time
use Scalar::Util 'blessed';
use CPAN::InGit::MirrorTree;
use Fcntl 'LOCK_EX';
use JSON::PP;
use File::Temp;
use POSIX ();
use Log::Any '$log';
use CPAN::Meta 2.150010;
use Carp;
use Moo;
use v5.36;


sub BUILDARGS($class, @list) {
   unshift @list, 'git_repo' if @list == 1;
   my $args= $class->next::method(@list);
   $args->{git_repo}= delete $args->{repo} if defined $args->{repo};
   $args;
}

has git_repo                  => ( is => 'ro', required => 1, coerce => \&_open_repo );
has git_author_name           => ( is => 'rw', default => 'CPAN::InGit' );
has git_author_email          => ( is => 'rw', default => 'CPAN::InGit@localhost' );

has workdir_branch_name       => ( is => 'lazy' );
sub _build_workdir_branch_name($self) {
   return undef if $self->git_repo->is_bare || $self->git_repo->is_head_detached;
   return $self->git_repo->head->shorthand;
}

BEGIN {
   # permit defining it before the package is loaded
   eval q{ our @allowed_upstreams= map "https://$_/",
             qw( www.cpan.org cpan.org cpan.metacpan.org backpan.perl.org ) }
      unless defined *allowed_upstreams{ARRAY};
}
our @allowed_upstreams;
has allowed_upstreams         => ( is => 'rw', default => sub { [ @allowed_upstreams ] } );
has download_limit            => ( is => 'rw' );
has downloaded_bytes          => ( is => 'rw', default => 0 );

# Called before and after each download from an upstream
sub _check_download_limit($self, $path) {
   my $limit= $self->download_limit or return;
   CPAN::InGit::DownloadLimit->throw(limit => $limit, path => $path)
      if $self->downloaded_bytes >= $limit;
}
sub _count_download($self, $bytes) {
   $self->downloaded_bytes($self->downloaded_bytes + $bytes);
}

has useragent                 => ( is => 'lazy' );
sub _build_useragent($self) {
   require Mojo::UserAgent;
   return Mojo::UserAgent->new;
}

has cve_feed_url              => ( is => 'rw', default => 'https://raw.githubusercontent.com/briandfoy/cpan-security-advisory/master/cpan-security-advisory.json' );
has cve_feed_path             => ( is => 'rw', lazy => 1, builder => 1 );
has cve_feed_max_age          => ( is => 'rw', default => 12*60*60 );
sub _build_cve_feed_path($self) {
   return $self->git_repo->path . 'cpan-ingit-cpansa.json';
}


sub load_advisories($self, %options) {
   require CPAN::InGit::Advisories;
   my $path= $options{path} // $self->cve_feed_path;
   my $refresh= $options{refresh};
   my $mtime= (stat $path)[9];
   my $bytes;
   my $want_fetch= defined $refresh? $refresh : !defined $mtime || $mtime < time - $self->cve_feed_max_age;
   if (!$want_fetch) {
      defined $mtime or croak "No copy of the CVE list at '$path', and not allowed to download it";
   }
   else {
      my $error;
      eval {
         require Mojo::Date;
         my $url= $self->cve_feed_url;
         my %cond;
         if (defined $mtime) {
            $cond{'If-Modified-Since'}= Mojo::Date->new($mtime)->to_string;
            # The ETag is only meaningful for the copy it was saved with
            if (open my $fh, '<:raw', "$path.etag") {
               my $etag= <$fh> // '';
               chomp $etag;
               $cond{'If-None-Match'}= $etag if $etag =~ /\A(?:W\/)?"[\x21\x23-\x7E]*"\z/;
            }
         }
         my $tx= $self->useragent->get($url, %cond? \%cond : ());
         my $res= $tx->result;
         $log->debugf(" GET %s -> %s %s", $url, $res->code, $res->message);
         if (defined $mtime && $res->code == 304) {
            utime undef, undef, $path;
         }
         elsif ($res->is_success) {
            $bytes= $res->body;
            # Refuse to replace a good copy with something which isn't a feed
            CPAN::InGit::Advisories->new_from_json($bytes);
            my $tmp= File::Temp->new(TEMPLATE => "$path.XXXXXX");
            binmode $tmp;
            $tmp->print($bytes) && $tmp->close or die "write($tmp): $!\n";
            chmod 0666 & ~umask, "$tmp";
            # Never leave the ETag of the previous copy beside a new one
            unlink "$path.etag";
            rename "$tmp", $path or die "rename($tmp, $path): $!\n";
            $tmp->unlink_on_destroy(0);
            my $etag= $res->headers->etag;
            if (defined $etag && length $etag) {
               if (open my $fh, '>:raw', "$path.etag") {
                  print $fh "$etag\n";
                  close $fh or $log->warnf("write(%s.etag): %s", $path, $!);
               }
               else { $log->warnf("open(%s.etag): %s", $path, $!) }
            }
         }
         else {
            die $res->code.' '.$res->message."\n";
         }
         $mtime= (stat $path)[9];
         1;
      } or do {
         chomp($error= $@);
         $error =~ s{ at \S+ line \d+\.\z}{};
         undef $bytes;
         defined $mtime or croak "Can't download the CVE list: $error";
         $log->warnf("Can't refresh the CVE list (%s); using the copy from %s",
            $error, POSIX::strftime('%Y-%m-%d %H:%M:%S UTC', gmtime $mtime));
      };
   }
   unless (defined $bytes) {
      open my $fh, '<:raw', $path or croak "open($path): $!";
      local $/;
      $bytes= <$fh>;
   }
   return CPAN::InGit::Advisories->new_from_json($bytes, source_path => $path, fetched => $mtime);
}

has dist_cache_path           => ( is => 'lazy' );
sub _build_dist_cache_path($self) {
   return $self->git_repo->path . 'cpan-ingit-cache.git';
}

has dist_cache_repo           => ( is => 'lazy' );
sub _build_dist_cache_repo($self) {
   my $path= $self->dist_cache_path;
   my $repo= eval {
      -d $path or Git::Raw::Repository->init($path, 1);
      -w "$path/refs" or die "not writable\n";
      $self->_link_dist_cache($path);
   };
   unless ($repo) {
      $self->{_dist_cache_tmpdir}= File::Temp->newdir('cpan-ingit-cache-XXXXXXXX', TMPDIR => 1);
      $path= $self->{_dist_cache_tmpdir}->dirname;
      Git::Raw::Repository->init($path, 1);
      $repo= $self->_link_dist_cache($path);
   }
   return $repo;
}

# Make the objects of the main repo readable from the cache repo, and return the cache repo
sub _link_dist_cache($self, $path) {
   my $git_dir= Git::Raw::Repository->open($path)->path;
   my $alternates= $self->git_repo->path . "objects\n";
   my $fname= $git_dir . 'objects/info/alternates';
   my $current= '';
   if (open my $in, '<:raw', $fname) { local $/; $current= <$in> // ''; }
   if ($current ne $alternates) {
      mkdir $git_dir . 'objects/info';
      open my $out, '>:raw', $fname or die "open($fname): $!\n";
      $out->print($alternates) && $out->close or die "write($fname): $!\n";
   }
   return Git::Raw::Repository->open($path);
}

sub _open_repo($thing) {

   return $thing if blessed($thing) && $thing->isa('Git::Raw::Repository');
   return Git::Raw::Repository->open("$thing");
}


sub get_archive_tree($self, $branch_or_tag_or_id, %options) {
   my ($tree, $origin)= $self->lookup_tree($branch_or_tag_or_id);
   return undef unless $tree;

   my $branch= $origin && ref($origin)->isa('Git::Raw::Branch')? $origin : undef;

   # If HEAD requested or using the branch pointed to by HEAD, and if it has a work directory,
   # then apply any changes to the workdir.
   my $use_workdir= ($options{use_workdir} // 1) && !$self->git_repo->is_bare
      && (($branch && $branch->is_head) || $branch_or_tag_or_id eq 'HEAD');

   # Does it look like an ArchiveTree?
   my $config_blob;
   if ($use_workdir) {
      my $ent= $self->git_repo->index->find('cpan_ingit.json');
      return undef unless $ent;
      $config_blob= $ent->blob;
   } else {
      my $ent= $tree->entry_bypath('cpan_ingit.json');
      return undef unless $ent;
      $config_blob= $ent->object;
   }
   my $cfg= JSON::PP->new->relaxed->decode($config_blob->content);
   my $class= $cfg->{upstream_url}? 'CPAN::InGit::MirrorTree' : 'CPAN::InGit::ArchiveTree';
   return $class->new(
      parent => $self,
      tree => $tree,
      _archive_origin => $origin // ($branch_or_tag_or_id eq 'HEAD'? $self->git_repo->head : undef),
      name => $branch? $self->local_branch_name($branch) : "$branch_or_tag_or_id",
      use_workdir => $use_workdir,
      (branch => $branch)x!!$branch,
   );
}


sub create_archive_tree($self, $name, %params) {
   croak "Branch '$name' already exists"
      if Git::Raw::Branch->lookup($self->git_repo, $name, 1);
   croak "Branch '$name' already exists upstream"
      if Git::Raw::Branch->lookup($self->git_repo, $name, 0);
   my $t;
   if ($params{upstream_url}) {
      $t= CPAN::InGit::MirrorTree->new(%params, parent => $self);
      $t->add_upstream_package_details;
   } else {
      $t= CPAN::InGit::ArchiveTree->new(%params, parent => $self);
      $t->write_package_details;
   }
   # It won't exist until we create a commit and create a branch.
   $t->write_config;
   $t->commit("Called create_archive_tree", create_branch => $name);
   return $t;
}


sub _remote_names($self) {
   # longest first, in case one remote name is a prefix of another
   return sort { length $b <=> length $a or $a cmp $b } map $_->name, $self->git_repo->remotes;
}

sub lookup_branch($self, $name) {
   my $repo= $self->git_repo;
   my $branch= eval { Git::Raw::Branch->lookup($repo, $name, 1) };
   return $branch if $branch;
   my %found;
   for my $remote ($self->_remote_names) {
      my $b= eval { Git::Raw::Branch->lookup($repo, "$remote/$name", 0) } or next;
      $found{$remote}= $b;
   }
   return undef unless %found;
   return (values %found)[0] if keys %found == 1;
   my $default= eval { $repo->config->str('checkout.defaultRemote') };
   return $found{$default} if defined $default && $found{$default};
   croak "Branch '$name' exists on more than one remote (".join(', ', sort keys %found)
      ."); create a local branch or set checkout.defaultRemote";
}

sub local_branch_name($self, $branch) {
   my $name= $branch->shorthand;
   return $name unless $branch->is_remote;
   for my $remote ($self->_remote_names) {
      return substr($name, 1 + length $remote) if index($name, "$remote/") == 0;
   }
   return $name;
}

sub branch_names($self) {
   my $repo= $self->git_repo;
   my %names= map +( $_->shorthand => 1 ), $repo->branches('local');
   for my $branch ($repo->branches('remote')) {
      my $name= $self->local_branch_name($branch);
      # skip the symbolic origin/HEAD, and anything that isn't under a known remote
      $names{$name}= 1 unless $name eq 'HEAD' || $name eq $branch->shorthand;
   }
   return sort keys %names;
}


sub lookup_tree($self, $branch_or_tag_or_id) {
   my ($tree, $origin);
   defined $branch_or_tag_or_id or croak "missing argument";
   my $repo= $self->git_repo;
   if (blessed($branch_or_tag_or_id) && $branch_or_tag_or_id->isa('Git::Raw::Reference')) {
      $origin= $branch_or_tag_or_id;
      $tree= $origin->peel('tree');
   } elsif (blessed($branch_or_tag_or_id) && $branch_or_tag_or_id->isa('Git::Raw::Commit')) {
      $origin= $branch_or_tag_or_id;
      $tree= $origin->tree;
   } elsif (blessed($branch_or_tag_or_id) && $branch_or_tag_or_id->isa('Git::Raw::Tag')) {
      $origin= $branch_or_tag_or_id;
      $origin= $origin->target while $origin->isa('Git::Raw::Tag');
      $tree= $origin->isa('Git::Raw::Commit')? $origin->tree : $origin;
   } elsif ($branch_or_tag_or_id eq 'HEAD') {
      $tree= $repo->head->target->tree;
      $origin= $repo->is_head_detached? undef
             : $repo->head;
   } elsif ($origin= $self->lookup_branch($branch_or_tag_or_id)) {
      $tree= $origin->peel('tree');
   } elsif ($origin= eval { Git::Raw::Tag->lookup($repo, $branch_or_tag_or_id) }) {
      $tree= $origin->peel('tree');
   } elsif (my $obj= eval { $repo->lookup($branch_or_tag_or_id) }) {
      if ($obj->isa('Git::Raw::Commit')) {
         $origin= Git::Raw::Commit->lookup($repo, $obj->id);
         $tree= $origin->tree;
      } elsif ($obj->isa('Git::Raw::Tree')) {
         $tree= Git::Raw::Tree->lookup($repo, $obj->id);
      } elsif ($obj->isa('Git::Raw::Tag')) {
         $origin= Git::Raw::Tag->lookup($repo, $obj->id);
         $tree= $origin->target;
      }
   }
   return wantarray? ($tree, $origin) : $tree;
}


sub add_git_tree_to_tar($self, $tar, $path, $tree, $mtime=946684800) {
   unless ($tree->can('entries')) {
      my $id= $tree;
      $tree = Git::Raw::Tree->lookup($self->git_repo, $id)
         or die "Can't find TREE $id referenced by '$path'";
   }
   $self->add_git_dirent_to_tar($tar, "$path/".$_->name, $_, $mtime)
      for $tree->entries;
}

sub add_git_dirent_to_tar($self, $tar, $path, $dirent, $mtime=946684800) {
   if ($dirent->type == Git::Raw::Object::BLOB()) {
      my $mode = $dirent->file_mode;
      my $blob = Git::Raw::Blob->lookup($self->git_repo, $dirent->id)
         or die "Can't find BLOB ".$dirent->id." referenced by '$path'";
      # Check if it's a symlink (mode 0120000 or 40960 decimal)
      if (($mode & 0170000) == 0120000) {
         # Symlink: content is the target path
         $tar->add_data($path, $blob->content, { 
            mode => $mode,
            mtime => $mtime,
            type => Archive::Tar::Constant::SYMLINK,
            linkname => $blob->content
         });
      }
      else {
         # Regular file
         $tar->add_data($path, $blob->content, { mode => $mode, mtime => $mtime });
      }
   }
   elsif ($dirent->type == Git::Raw::Object::TREE()) {
      $self->add_git_tree_to_tar($tar, $path, $dirent->id, $mtime);
   }
   else {
      warn "Omitting $path from TAR, not a BLOB or TREE";
   }
}


sub new_signature($self) {
   Git::Raw::Signature->now($self->git_author_name, $self->git_author_email);
}


sub lookup_versions($self, $module_name) {
   for my $up ($self->upstream_mirrors->@*) {
      ...;
   }
}


sub cached_dist_tree($self, $key, $builder=undef) {
   my $repo= $self->dist_cache_repo;
   # v1 is the version of the unpacking rules (such as removal of the wrapper directory)
   $key =~ m{\A[a-z]+/[0-9a-f]+\z} or croak "Invalid dist cache key '$key'";
   my $refname= "refs/dists/v1/$key";
   my $ref= Git::Raw::Reference->lookup($refname, $repo);
   return $ref->target if $ref;
   # A ref to a blob describing the limit, if this archive was refused before
   my $refused_name= "refs/dists/v1-refused/$key";
   _check_refused_dist($repo, $refused_name);
   return undef unless $builder;

   # Publish only completed trees.  Recheck after locking in case another process built it.
   open my $lock, '>>', $repo->path.'dist-cache.lock' or croak "Open dist cache lock: $!";
   flock $lock, LOCK_EX or croak "Lock dist cache: $!";
   $ref= Git::Raw::Reference->lookup($refname, $repo);
   return $ref->target if $ref;
   # limit was raised or removed since, so try again
   _check_refused_dist($repo, $refused_name)->delete
      if Git::Raw::Reference->lookup($refused_name, $repo);
   my $tree;
   unless (eval { $tree= $builder->(); 1 }) {
      my $err= $@;
      if (blessed($err) && $err->isa('CPAN::InGit::ArchiveLimit')) {
         my $json= JSON::PP->new->canonical->encode({ map +($_ => $err->$_), qw( archive limit value ) });
         Git::Raw::Reference->create($refused_name, $repo, Git::Raw::Blob->create($repo, $json), 1);
      }
      die $err;
   }
   return undef unless defined $tree;
   Git::Raw::Reference->create($refname, $repo, $tree);
   return $tree;
}

# Die if the dist was refused for exceeding a limit which hasn't been raised since.
# Returns the ref of the refusal, if any.
sub _check_refused_dist($repo, $refused_name) {
   my $refused= Git::Raw::Reference->lookup($refused_name, $repo) or return undef;
   my $info= eval { JSON::PP->new->decode($refused->target->content) } // {};
   my $current= $CPAN::InGit::MutableTree::archive_limits{$info->{limit} // ''};
   die CPAN::InGit::ArchiveLimit->new(%$info)
      if $current && defined $info->{value} && $current <= $info->{value};
   return $refused;
}

#=method parse_cpanfile_snapshot
#
#  $distribution_spec= $cpan_repo->parse_cpanfile_snapshot($file_contents);
#
#Given a scalar with the content of a cpanfile.snapshot from L<Carton>, this returns the data of
#that file as a hierarchial structure:
#
#  {
#    "Distribution-Name-1.002003" => {
#      "pathname" => "A/AU/AUTHOR/Distribution-Name-1.002003.tar.gz",
#      "provides" => {
#        "Distribution::Name" => '1.002003',
#        ...
#      },
#      "requirements" => {
#        "Dependency" => "2.05",
#        ...
#      }
#    }
#  }
#
#=cut


sub _upstream_list($self) { ref $self? $self->allowed_upstreams : \@allowed_upstreams }

sub _url_port($url) { $url->port // ($url->protocol eq 'https'? 443 : 80) }

sub is_allowed_upstream($self, $url) {
   return 0 unless defined $url;
   require Mojo::URL;
   my $u= Mojo::URL->new($url);
   return 0 unless $u->protocol =~ /\Ahttps?\z/
      && !defined $u->userinfo && !defined $u->fragment && !length $u->query->to_string
      && length($u->host // '');
   for my $entry (map Mojo::URL->new($_), @{ $self->_upstream_list }) {
      next unless $entry->protocol eq $u->protocol
         && lc($entry->host // '') eq lc $u->host
         && _url_port($entry) == _url_port($u);
      my @prefix= grep length, @{ $entry->path->parts };
      my @parts= @{ $u->path->parts };
      return 1 if @parts >= @prefix && !grep $prefix[$_] ne $parts[$_], 0..$#prefix;
   }
   return 0;
}

sub update_allowed_upstreams($self, $spec) {
   require Mojo::URL;
   my $append= $spec =~ s/^\+//;
   my @urls= grep length, split /\s*,\s*/, $spec;
   for (@urls) {
      my $u= Mojo::URL->new($_);
      croak "Invalid upstream URL '$_'; expected an http or https URL"
         unless $u->protocol =~ /\Ahttps?\z/ && length($u->host // '');
   }
   my $list= $self->_upstream_list;
   @$list= ( ($append? @$list : ()), @urls );
   return $list;
}

# Parse a byte count for a command-line option, like "4096", "64K", "256M" or "1G"
sub _parse_size($text) {
   my ($n, $unit)= $text =~ /\A\s*([0-9]+)\s*([KMG]?)(?:i?B)?\s*\z/i
      or die "Invalid size '$text'; expected a number of bytes with optional K, M or G suffix\n";
   return $n * (1 << (10 * index('KMG', uc $unit) + 10)) if length $unit;
   return $n;
}

sub _context {
   my $context= substr($_, pos($_), $_[0]);
   $context =~ s/\r/\\r/g;
   $context =~ s/\n/\\n/g;
   return $context;
}
sub _parse_cpanfile_snapshot($self, $text) {
   # TODO: use official module if available, else fall back to this:
   my %distributions;
   local $_= $text;
   unless (eval {
      /^# carton snapshot format: version 1.0\r?\n/mgc
         or die "Unsupported cpanfile.snapshot version\n";
      /\GDISTRIBUTIONS\r?\n/gc
         or die "expected DISTRIBUTIONS\n";
      while (length > pos) {
         my ($dist_name)= /\G  (\S+)\r?\n/gc
            or die "expected dist name\n";
         my $dist= $distributions{$dist_name}= {};
         while (/\G    (\w[^\r\n:]*): *(.*?)\r?\n/gc) {
            my ($attr, $val)= ($1, $2);
            if (length $val) {
               $dist->{$attr}= $val;
            } else {
               while (/\G      (.*)\r?\n/gc) {
                  push @{ $dist->{$attr} }, $1;
               }
            }
            die "Unexpected sub-element of $dist_name $attr\n"
               if /\G      /gc;
         }
         die "Unexpected sub-element of $dist_name\n"
            if /\G    /gc;
         # convert 'provides' and 'requirements' to hashrefs of versions
         for (qw( provides requirements )) {
            if (ref $dist->{$_} eq 'ARRAY') {
               $dist->{$_}= { map +((split ' ')[0,1]), @{$dist->{$_}} };
            }
         }
      }
      1;
   }) {
      chomp $@;
      my $context= _context(20);
      croak "syntax error: $@, near \"$context\"";
   }
   \%distributions;
}



package CPAN::InGit::DownloadLimit {
   use overload '""' => sub { $_[0]{message} }, fallback => 1;


   sub new($class, %fields) {
      my ($limit, $path)= @fields{qw( limit path )};
      bless { limit => $limit, path => $path,
         message => "Not downloading $path: this process has reached its download limit of $limit bytes\n" }, $class;
   }
   sub throw($class, %fields) { die $class->new(%fields) }
   sub limit($self)   { $self->{limit} }
   sub path($self)    { $self->{path} }
   sub message($self) { $self->{message} }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

CPAN::InGit - Manage custom CPAN trees to pin versions for your projects

=head1 SYNOPSIS

Using the module:

  my $git_repo= Git::Raw::Repository->discover($repo_path // getcwd);
  my $cpan_repo= CPAN::InGit->new(git_repo => $git_repo);
  
  # Create a mirror of public CPAN
  # Setting "upstream_url" creates a partial mirror which advertises all
  # current public CPAN versions of modules, and fetches dists on demand
  # and commits them to that branch, as a cache.
  $cpan_repo->create_archive_tree('www_cpan_org', upstream_url => 'https://www.cpan.org');
  
  # Create a branch to be the per-application tree of modules.
  # Configure it to "import_modules" from branch "www_cpan_org".
  $cpan_repo->create_archive_tree('my_app',
    default_import_sources => ['www_cpan_org'],
    corelist_perl_version => '5.026003',
  );
  
  # This pulls modules Catalyst and DBIx::Class from the www_cpan_org branch
  # (which fetches and commits on demand) and then adds them to the package
  # index of branch 'my_app'.
  my $app_pan= $cpan_repo->get_archive_tree('my_app');
  $app_pan->import_modules({
    'Catalyst' => 0,
    'DBIx::Class' => 0,
  });
  
  # Commit the changes to branch 'my_app'
  $app_pan->commit("Added Catalyst and DBIx::Class");
  
  # This only pulls Log::Any because the versions of Catalyst and DBIx::Class
  # are already satisfied, even if a new version of DBIx::Class is available,
  # and even if a new version is indexed in branch 'www_cpan_org'.
  # The versions are pinned until you request a newer version.
  $app_pan->import_modules({
    'Catalyst' => 0,
    'DBIx::Class' => 0,
    'Log::Any' => 1,
  });

Using the command line to do the same as above:

  mkdir localpan && cd localpan && git init
  cpangit-create --upstream_url=https://www.cpan.org www_cpan_org
  cpangit-create --from=www_cpan_org --corelist=v5.26 my_app
  cpangit-add --branch=my_app Catalyst DBIx::Class
  cpangit-add --branch=my_app Catalyst DBIx::Class Log::Any
  cpangit-server -l http://localhost:3000 &
  cpanm -M http://localhost:3000/my_app/ Catalyst DBIx::Class

=head1 DESCRIPTION

B<WARNING> This module is in an early state of development, and the API is not final.

C<CPAN::InGit> is a concept that instead of using Carton and a cpanfile.spanshot to request
an exact list of modules for your project, you store the exact list in a Git repo and then serve
that as a CPAN mirror to your CPAN client as if these are the only versions of modules that
exist.  You can then use any CPAN client you like without fussing with where it will install the
modules or how it will decide when to upgrade versions of dependencies.

Eventually, I plan to have functionality to help "curate" a collection of CPAN modules, such as
applying patches for known issues in modules, ensuring application branches upgrade to those
patched versions, upgrading back to the public CPAN verison when the fix gets picked up by the
primary author, or identifying when dependencies have CVEs that require an upgrade.

=head3 Features

=over

=item *

It's your own private CPAN (DarkPAN) with all the benefits that entails.
(such as private distributions or patching public distributions)

=item *

By hosting CPAN modules on your own infrastructure, you can avoid hammering public CPAN with
your CI/CD builds every time you push a commit.

=item *

The data is stored in Git, so it's version controlled and compressed.
You can revert to a previous environment for your application with a simple "git revert".

=item *

The server serves each B<branch> as its own mirror URL, so it's actually like an unlimited
number of DarkPANs hosted on the same server.  You can reference the server sub-path with
your project's Dockerfile like C<< cpanm -M http://ingit-server.local/my_app_branch/ >>.

=item *

This module reads directly from the Git repo storage without needing a checkout.
You can point the server at the same repository being hosted by
L<Gitea|https://about.gitea.com/products/gitea/>.

=item *

Removes the need for cpanfile.snapshot or Carton, because now the DarkPAN mirror is versioning
your environment for each application.

=back

=head1 ATTRIBUTES

=head2 git_repo

An instance of L<Git::Raw::Repository> (which wraps libgit2.so) for accessing the git structures.
You can pass this attribute to the constructor as a simple directory path which gets inflated
to a Repository object.

=head2 git_author_name

Name used for commits generated by this library.  Defaults to 'CPAN::InGit'

=head2 git_author_email

Email used for commits generated by this library.  Defaults to 'CPAN::InGit@localhost'

=head2 useragent

The L<Mojo::UserAgent> object used when downloading files from the real CPAN.

=head2 download_limit

The total number of bytes that mirrors (L<CPAN::InGit::MirrorTree>) using this object may
download from upstreams, or C<undef> or C<0> for no limit (the default).  When the total
downloaded (L</downloaded_bytes>) has reached it, downloading another file dies with a
L</CPAN::InGit::DownloadLimit> exception.  L<cpangit-server> sets this with
C<--max-cache-size>, because what the server downloads is written to the repository without
being committed, where it uses disk space until C<git gc> removes it.

=head2 downloaded_bytes

The total number of bytes downloaded from upstreams by mirrors using this object.

=head2 allowed_upstreams

An arrayref of the upstream URLs which mirrors (L<CPAN::InGit::MirrorTree>) may download from.
The default is a copy of the global C<@CPAN::InGit::allowed_upstreams>, which lists the public
CPAN by https: C<www.cpan.org>, C<cpan.org>, C<cpan.metacpan.org>, and C<backpan.perl.org>.
(You may assign the global before loading this module.)  See L</is_allowed_upstream> for how
URLs are matched, and L</update_allowed_upstreams> to change the list.

The C<upstream_url> of a mirror is configured in its branch, which might have been fetched from
someone else's repository, so this list lets the person running the program decide which hosts
it may contact.  A mirror refuses to fetch from an C<upstream_url> which is not allowed, and
skips an C<upstream_backup_url> which is not allowed.  L<CPAN::InGit::Server> serves such a
mirror without fetching anything.

=head2 dist_cache_path

Path of the Git repository used for L</dist_cache_repo>.  The default is a directory named
C<cpan-ingit-cache.git> inside of the Git directory of L</git_repo>.

=head2 dist_cache_repo

A bare L<Git::Raw::Repository> holding the unpacked contents of distribution archives, so
that they can be browsed and compared as Git trees.  (see L<CPAN::InGit::DistTree>)
It is created on demand.  It has the object store of L</git_repo> as an "alternate", so it
can read every object of the main repository, but everything written to it stays out of your
main repository.  It only holds data that can be re-created, and can be deleted at any time.

If L</dist_cache_path> can't be created or written, a temporary directory is used instead
and removed when this object is destroyed.

=head2 cve_feed_url

URL of the CPAN Security Advisory database.  The default is C<cpan-security-advisory.json>
of L<https://github.com/briandfoy/cpan-security-advisory>, the data of L<CPANSA::DB>, and is
the same file the web interface uses.  The format of the
L<cpansa-feed|https://github.com/CPAN-Security/cpansa-feed> is also understood.

=head2 cve_feed_path

Path of the file holding the latest downloaded copy of the feed.  The default is a file named
C<cpan-ingit-cpansa.json> inside of the Git directory of L</git_repo>.  There is only ever
one copy; it is replaced when a newer one is downloaded, and can be deleted at any time.
The C<ETag> of the download, if the server gave one, is kept beside it in a file of the same
name with C<.etag> appended.

=head2 cve_feed_max_age

Number of seconds for which the downloaded feed is used without asking the server whether
there is a newer one.  Defaults to 12 hours.

=head1 METHODS

=head2 load_advisories

  my $advisories= $cpan_repo->load_advisories(%options);

Return a L<CPAN::InGit::Advisories> object for the CPAN Security Advisory feed, downloading
it to L</cve_feed_path> when there is no copy or the copy is older than
L</cve_feed_max_age>.  The download is conditional (C<If-None-Match> with the C<ETag> of the
copy, and C<If-Modified-Since>), so an unchanged feed is not transferred again.  If the
download fails and there is an older copy, a warning is logged and the older copy is used.
If there is no copy at all, this dies.

This doesn't complain about a feed which the server has stopped updating; see
L<CPAN::InGit::Advisories/stale_warning>.

Options:

=over

=item path

Use this file instead of L</cve_feed_path>

=item refresh

True to ask the server for a newer feed regardless of the age of the copy.  False (but
defined) to never use the network, and die if there is no copy.

=back

=head2 get_archive_tree

  $mirror= $cpan_repo->get_archive_tree($branch_or_tag_or_id, %options);
  # %options:
  #   use_workdir => 0,  # never use the working directory and index

Return a L<ArchiveTree object|CPAN::InGit::ArchiveTree> for the given
branch name, git tag, or commit hash. A Git::Raw::Reference, Git::Raw::Tag,
or Git::Raw::Commit object can also select a tree without resolving a name.
This tree must look like an archive
(having C<< /cpan_ingit.json >>) or it will return C<undef>.

If the repository has a working directory and the tree is C<HEAD> or the branch it points to,
the ArchiveTree reads from the index and writes changes to the working directory and index
(see L<CPAN::InGit::MutableTree/use_workdir>), unless option C<use_workdir> is false.

=head2 create_archive_tree

  $mirror= $cpan_repo->create_archive_tree($branch_name, %params);

Create a new mirror branch.  The branch must not already exist.

=head2 lookup_branch

  $branch= $cpan_repo->lookup_branch($name);

Return the L<Git::Raw::Branch> of this name, or C<undef>.  A local branch is preferred.  If
there is none, this falls back to the remote-tracking branch of the same name (like
C<origin/$name>), so that a fresh clone works before its local branches have been created.
Nothing is created by looking: the local branch comes into existence, tracking the remote
one, when a L<tree|CPAN::InGit::MutableTree/commit> of the remote branch is committed.

If more than one remote has a branch of this name, the remote named by the Git setting
C<checkout.defaultRemote> is used, and without that setting this dies.

=head2 local_branch_name

  $name= $cpan_repo->local_branch_name($branch);

Return the name by which L</lookup_branch> finds this branch: the short name of a local
branch, and the short name without the remote for a remote-tracking branch.

=head2 branch_names

  @names= $cpan_repo->branch_names;

Return the sorted names of every branch L</lookup_branch> can find, local or remote.

=head2 lookup_tree

  $tree= $cpan_repo->lookup_tree($branch_or_tag_or_commit);
  ($tree, $origin)= $cpan_repo->lookup_tree($branch_or_tag_or_commit);

Return the L<Git::Raw::Tree> object for the given branch name, git tag, or commit hash.
A branch name is resolved by L</lookup_branch>, so it may be a branch that only exists on a
remote.
Returns C<undef> if not found.  In list context, it returns both the tree and the origin object
(commit, branch, or tag) for that tree.

=head2 add_git_tree_to_tar

  $mirrorInGit->add_git_tree_to_tar($tar, $path, $tree);

This utility function adds L<Git trees|Git::Raw::Tree> to a L<tar archve|Archive::Tar>,
calling L</add_git_dirent_to_tar> for each entry.  C<$path> provides the name for the root
of the tree within the archive.  C<undef> or empty string means the tree I<will be> the root of
the archive. Both helpers accept an optional final modification time in Unix seconds,
defaulting to 2000-01-01 UTC.

=head2 add_git_dirent_to_tar

  $mirrorInGit->add_git_dirent_to_tar($tar, $path, $dirent);

This utility function adds L<Git directory entries|Git::Raw::Tree::Entry> to a
L<tar archve|Archive::Tar>.  It recurses subdirectories and handles symlinks.
The C<$path> is used for the destination name instead of C<< $dirent->name >>.

=head2 new_signature

Returns a L<Git::Raw::Signature> that will be used for commits authored by this module.
Signatures contain a timestamp, so the library generates new signatures frequently during
operation.

=head2 lookup_versions

  $version_list= $cpan_repo->lookup_versions($module_name);

This returns a list of all versions of that module which are already cached in any Mirror of
this repo, and also any version which is available from any of the upstream mirrors listed in
L</upstream_mirrors>.

=head2 cached_dist_tree

  $git_tree= $cpan_repo->cached_dist_tree($key);
  $git_tree= $cpan_repo->cached_dist_tree($key, sub { ...; return $git_tree });

Look up a L<Git::Raw::Tree> of an unpacked distribution in the L</dist_cache_repo> by a
key (any string, by convention prefixed with the kind of key such as C<"blob/$blob_id">).
If it isn't cached and you supply a coderef, the coderef is called to build the tree in
L</dist_cache_repo> and the result is cached.  Builders are serialized by a lock file so
that concurrent processes don't unpack the same archive twice.  The coderef may return
C<undef> to cache nothing.

If the coderef dies because the archive exceeds a limit (a L<CPAN::InGit::ArchiveLimit>), the
refusal is cached too, and later calls (with or without a coderef) die with the same exception
without unpacking the archive again.  A refusal is forgotten once that limit in
C<%CPAN::InGit::MutableTree::archive_limits> is raised above the size that was refused, or
disabled.

=head2 is_allowed_upstream

  $bool= $cpan_repo->is_allowed_upstream($url);
  $bool= CPAN::InGit->is_allowed_upstream($url);  # using @CPAN::InGit::allowed_upstreams

Returns true if C<$url> is C<http> or C<https> without a user name, query, or fragment, and has
the same scheme, host, and port as an entry of L</allowed_upstreams> and a path beneath the
path of that entry.  For example, C<https://darkpan.example.com/cpan/> allows
C<https://darkpan.example.com/cpan/> and C<https://darkpan.example.com/cpan/mirror2/>, but not
C<http://darkpan.example.com/cpan/> or C<https://darkpan.example.com/other/>.

=head2 update_allowed_upstreams

  $cpan_repo->update_allowed_upstreams('https://a.example/,https://b.example/');
  CPAN::InGit->update_allowed_upstreams('+https://darkpan.example.com/');

Apply the value of a command-line option like C<--allowed-upstreams>: a comma-separated list of
URLs which replaces L</allowed_upstreams>, or if it begins with C<+>, is added to it.  An empty
string allows no upstream at all.  Called on the class, this changes the global default
C<@CPAN::InGit::allowed_upstreams>, which objects created later will copy.  Dies if an entry is
not an C<http> or C<https> URL with a host.

=head1 SEE ALSO

=over

=item L<App::opan>

App::opan is quite similar in spirit, and stores the mirror as files that can be simply checked
into version control.  It manages a list of pre-defined "PANs" like "upstream", "pinset",
"custom"... each of which plays a role in managing modules for one app.
There doesn't appear to be any concept for managing multiple apps or letting the server serve
branches or an older snapshot of the combined 'PANs.

=item L<CPAN::Mini::Inject>

This builds on L<CPAN::Mini> to inject custom files into a local tree that is mirroring
public CPAN.

=item L<Pinto>

Pinto is the same idea (with larger scope) but implemented on a SQL Database.
This necessitates a custom system of push/pull, user accounts, permissions, and so on.
It's also fairly heavy on dependencies (Moose, DBIx::Class)

=item L<Carton>

Carton is a system for installing perl modules and tracking all their versions and dependencies
and storing that in a C<cpanfile.snapshot> so that the exact same modules can be installed on
future runs.  Carton requires that all modules get installed into the local-lib directory (so it
can't utilize system-installed perl libraries) and doesn't provide any way to patch CPAN modules
before installing them.

=back

=head1 CPAN::InGit::DownloadLimit

The exception thrown when downloading a file would go beyond L</download_limit>.  It stringifies
to the error message, and has methods C<limit> (the number of bytes), and C<path> (the file
that was not downloaded).

=head1 VERSION

version 0.012

=head1 AUTHOR

Michael Conrad <mike@nrdvana.net>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Michael Conrad, and IntelliTree Solutions.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
