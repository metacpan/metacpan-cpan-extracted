use strict;
use warnings;

my $output_name = shift;
open my $fh, '>', $output_name;

print $fh <<'END';

#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"


typedef struct statx* File__StatX;

#define statx_new(class) safecalloc(1, sizeof(struct statx))
#define statx__do_statx statx
#define statx__do_fstatx(fd, flags, mask, self) statx(fd, "", flags | AT_EMPTY_PATH, mask, self)
#define statx_mask(self) (self->stx_mask)

#define STATX_TYPEMODE (STATX_TYPE | STATX_MODE)

typedef struct timespec* Time__Spec;
typedef int SysRet;
typedef int FileDescriptor;
typedef int DirDescriptor;

MODULE = File::StatX				PACKAGE = File::StatX		PREFIX = statx_

TYPEMAP: <<TYPEMAP
	File::StatX T_OPAQUEOBJ
	Time::Spec T_OPAQUEOBJ
	FileDescriptor  T_FILE_DESCRIPTOR
	DirDescriptor T_DIR_DESCRIPTOR
TYPEMAP

BOOT:
	HV* stash = gv_stashpvs("File::StatX", GV_ADD | GV_ADDMULTI);
	AV* exports = get_av("File::StatX::EXPORT_OK", GV_ADD);

END

my @stat_constants = map { "STATX_$_" } qw/MODE NLINK UID GID ATIME MTIME CTIME INO SIZE BLOCKS BASIC_STATS BTIME ALL/;
my @at_constants = map { "AT_$_" } qw/NO_AUTOMOUNT SYMLINK_NOFOLLOW STATX_SYNC_AS_STAT STATX_FORCE_SYNC STATX_DONT_SYNC/;
for my $constant (@stat_constants, @at_constants) {
	print $fh <<"END";
	av_push(exports, newSVpvs("$constant"));
	newCONSTSUB(stash, "$constant", newSVuv($constant));

END
}

my @constants_maybe = qw/MNT_ID DIOALIGN MNT_ID_UNIQUE SUBVOL WRITE_ATOMIC DIO_READ_ALIGN/;
for my $constant (@constants_maybe) {
	print $fh <<"END";
	av_push(exports, newSVpvs("STATX_$constant"));
#ifdef STATX_$constant
	newCONSTSUB(stash, "STATX_$constant", newSVuv(STATX_$constant));
#else
	newCONSTSUB(stash, "STATX_$constant", newSVuv(0));
#endif

END
}

print $fh <<'END';


File::StatX statx_new(class)

SysRet statx__do_statx(DirDescriptor dir, const char* path, int flags, unsigned mask, File::StatX self)

SysRet statx__do_fstatx(FileDescriptor fd, int flags, unsigned mask, File::StatX self)

UV statx_mask(File::StatX self)

END

my %uv_methods = (
	blksize    => 'BLOCKS',
	nlink      => 'NLINK',
	uid        => 'UID',
	gid        => 'GID',
	mode       => 'TYPEMODE',
	ino        => 'INO',
	size       => 'SIZE',
	blocks     => 'BLOCKS',
	dev_major  => 'BASIC_STATS',
	dev_minor  => 'BASIC_STATS',
	rdev_major => 'BASIC_STATS',
	rdev_minor => 'BASIC_STATS',
);
for my $key (sort keys %uv_methods) {
	print $fh <<"END";
SV* $key(File::StatX self)
CODE:
	if (self->stx_mask & STATX_$uv_methods{$key})
		RETVAL = newSVuv(self->stx_$key);
	else
		RETVAL = &PL_sv_undef;
OUTPUT:
	RETVAL

END
}

my %time_methods = (
	atime => 'ATIME',
	btime => 'BTIME',
	ctime => 'CTIME',
	mtime => 'MTIME',
);
for my $key (sort keys %time_methods) {
	print $fh <<"END";
Time::Spec $key(File::StatX self)
CODE:
	if (self->stx_mask & STATX_$time_methods{$key}) {
		RETVAL = safecalloc(1, sizeof(struct timespec));
		RETVAL->tv_sec = self->stx_$key.tv_sec;
		RETVAL->tv_nsec = self->stx_$key.tv_nsec;
	}
	else
		XSRETURN_UNDEF;
OUTPUT:
	RETVAL

END
}

my %maybe_methods = (
	mnt_id                    => 'MNT_ID',
	subvol                    => 'SUBVOL',
	atomic_write_unit_min     => 'WRITE_ATOMIC',
	atomic_write_unit_max     => 'WRITE_ATOMIC',
	atomic_write_segments_max => 'WRITE_ATOMIC',
	atomic_write_unit_max_opt => 'WRITE_ATOMIC',
	dio_mem_align             => 'DIO_ALIGN',
	dio_offset_align          => 'DIO_ALIGN',
	dio_read_offset_align     => 'DIO_READ_ALIGN',
);
my %maybe_defines = map { $_ => "STATX_$maybe_methods{$_}" } keys %maybe_methods;
$maybe_defines{atomic_write_unit_max_opt} = 'HAS_WRITE_UNIX_MAX_OPT';

for my $key (sort keys %maybe_methods) {
	print $fh <<"END";
SV* $key(File::StatX self)
CODE:
#ifdef $maybe_defines{$key}
	if (self->stx_mask & STATX_$maybe_methods{$key})
		RETVAL = newSVuv(self->stx_$key);
	else
#endif
		RETVAL = &PL_sv_undef;
OUTPUT:
	RETVAL

END
}

my @attributes = qw/compressed immutable append nodump encrypted verity write_atomic dax mount_root/;
for my $key (sort @attributes) {
	print $fh <<"END";
SV* $key(File::StatX self)
CODE:
#ifdef STATX_ATTR_\U$key\E
	if (self->stx_attributes_mask & STATX_ATTR_\U$key\E)
		RETVAL = boolSV(self->stx_attributes & STATX_ATTR_\U$key\E);
	else
#endif
		RETVAL = &PL_sv_undef;
OUTPUT:
	RETVAL

END

}
