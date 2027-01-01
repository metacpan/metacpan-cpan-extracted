#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <errno.h>
#include <stdlib.h>
#include <unistd.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/bio.h>
#include <openssl/rand.h>
#include <openssl/ts.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/x509v3.h>
#include <openssl/x509_vfy.h>
#include <openssl/opensslv.h>

#define _TS_NONONCE		0
#define _TS_NONCE		1
#define _TS_NOCERT		0
#define _TS_CERT		1
#define _TS_VFY_DIGEST	0
#define _TS_VFY_QUERY	1

#define NONCE_LENGTH	64

/* -- misc local stuff -- */

struct t_accuracy {
	int secs;
	int msecs;
	int usecs;
};

struct t_reply_status {
	long code;
	const char *code_text;
	const char **additional_texts;
	const char *failures;
	const char *failures_text;
};

static const char *error_string = NULL;
static const char *openssl_errors = NULL;

/* -- OpenSSL config values -- */

struct t_conf_item {
	const char *name;
	const char *value;
};

static struct t_conf_item conf[] = {
	{ "signer_digest", NULL },
	{ "default_policy", NULL },
	{ "other_policies", NULL },
	{ "digests", NULL },
	{ "accuracy", NULL },
	{ "clock_precision_digits", NULL },
	{ "ordering", NULL },
	{ "tsa_name", NULL },
	{ "ess_cert_id_chain", NULL },
	{ "ess_cert_id_alg", NULL },
};

/* --- Windows(tm) Fcntl lock replacement --- */

#ifdef _WIN32
#include <windows.h>

typedef struct {
	HANDLE handle;
	OVERLAPPED ov;
} serialLock;

static int serial_lock(serialLock *lock, const char *serial_file) {
	const char *lock_file = NULL;
	int ret = 0;

	if (serial_file == NULL)
		goto err;
	if ((lock_file = malloc(strlen(serial_file) + 5 + 1)) == NULL)
		goto err;
	strcpy(lock_file, serial_file);
	strcat(lock_file, ".lck");
	
	if ((lock->handle = CreateFileA(
		lock_file, GENERIC_READ | GENERIC_WRITE,
		FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_ALWAYS,
		FILE_ATTRIBUTE_NORMAL, NULL
	)) == INVALID_HANDLE_VALUE)
		goto err;

	ZeroMemory(&lock->ov, sizeof(lock->ov));

	if (!LockFileEx(lock->handle, LOCKFILE_EXCLUSIVE_LOCK, 0, 1, 0, &lock->ov)) {
		CloseHandle(lock->handle);
		goto err;
	}
	ret = 1;

err:
	free(lock_file);

	return ret;
}

static int serial_unlock(serialLock *lock) {
	int ret = UnlockFileEx(lock->handle, 0, 1, 0, &lock->ov) ? 0 : -1;

	CloseHandle(lock->handle);

	return ret
}
#endif
	
/* --- general utilities --- */

static const char *get_conf_value(const char *name) {
	int i;

	for (i = 0; i < sizeof(conf)/sizeof(struct t_conf_item); i++) {
		if (strcmp(conf[i].name, name) != 0)
			continue;
		return conf[i].value;
	}
	return NULL;
}

static void error_string_free(void) {
	free((char *)error_string);
	error_string = NULL;
}

static void set_error_string(const char *fmt, ...) {
	va_list args;
	int len;
	char *p = NULL;

	if (fmt == NULL)
		return;
			
	va_start(args, fmt);
	len = vsnprintf(NULL, 0, fmt, args);
	va_end(args);

	if (len < 0)
		return;

	if ((p = realloc((char *)error_string, len + 1)) == NULL)
		return;
	
	va_start(args, fmt);
	len = vsnprintf(p, len+1, fmt, args);
	va_end(args);

	if (len < 0)
		free(p);
	else
		error_string = p;
}

static STACK_OF(X509) *load_bundle_certs(const char *certs_file) {
	STACK_OF(X509) *certs = NULL;
	X509 *cert;
	BIO *bio;
	const char *error = NULL;

#if defined(OPENSSL_SYS_WINDOWS)
	if ((bio = BIO_new_file(certs_file, "rb")) == NULL) {
#else
	if ((bio = BIO_new_file(certs_file, "r")) == NULL) {
#endif
		error = "invalid on inaccessible file";
		goto err;
	}

	if ((certs = sk_X509_new_null()) == NULL) {
		error = "cert store creation failed";
		goto err;
	}

	for (;;) {
		if ((cert = PEM_read_bio_X509(bio, NULL, NULL, NULL)) == NULL) {
			// A PEM error "no start line" at EOF is expected; other errors
			// lead to a malformed input file
			unsigned long err = ERR_peek_last_error();
			if (err != 0) {
				ERR_clear_error();
				if (
					(ERR_GET_LIB(err) == ERR_LIB_PEM) && 
					(ERR_GET_REASON(err) == PEM_R_NO_START_LINE)
				)
					break;
				error = "malformed certs file";
				goto err;
			}
		}
		if (sk_X509_push(certs, cert) <= 0) {
			X509_free(cert);
			error = "failed to store a cert into stack";
			goto err;
		}
	}

err:	
	BIO_free(bio);
	if (error != NULL) {
		sk_X509_pop_free(certs, X509_free);
		certs = NULL;
		set_error_string("load_bundle_certs: %s", error);
	}
	return certs;
}

void reply_status_free(struct t_reply_status *status) {
	int i;

	if (status == NULL)
		return;
	if (status->additional_texts != NULL) {
		for (i = 0; status->additional_texts[i] != NULL; i++)
			free((char *)status->additional_texts[i]);
		free(status->additional_texts);
	}	
	free((char *)status->failures);
	free((char *)status->failures_text);
	free(status);
}

struct t_reply_status *get_reply_status(TS_RESP *reply) {
	struct t_reply_status *ret = NULL;
	TS_STATUS_INFO *info;
	const ASN1_BIT_STRING *bits;
	const STACK_OF(ASN1_UTF8STRING) *texts;
	int i;
	size_t cnt;
	const char *error = NULL;

	struct t_f_map {
		int bit;
		const char *text;
	};

	static const char *const status_map[] = { 
		"Granted",
		"Granted with modifications",
		"Rejected",
		"Waiting",
		"Revocation warning",
		"Revoked"
	};	  

	static const struct t_f_map failures_map[] = {
		{ TS_INFO_BAD_ALG,
			"unrecognized or unsupported algorithm identifier" },
		{ TS_INFO_BAD_REQUEST,
			"transaction not permitted or supported" },
		{ TS_INFO_BAD_DATA_FORMAT,
			"the data submitted has the wrong format" },
		{ TS_INFO_TIME_NOT_AVAILABLE,
			"the TSA's time source is not available" },
		{ TS_INFO_UNACCEPTED_POLICY,
			"the requested TSA policy is not supported by the TSA" },
		{ TS_INFO_UNACCEPTED_EXTENSION,
			"the requested extension is not supported by the TSA" },
		{ TS_INFO_ADD_INFO_NOT_AVAILABLE,
			"the additional information requested could not be understood "
			"or is not available" },
		{ TS_INFO_SYSTEM_FAILURE,
			"the request cannot be handled due to system failure" },
		{ -1, NULL }
	};

	if (reply == NULL) {
		error = "no reply provided";
		goto err;
	}

	// get status info and failures
	info = TS_RESP_get_status_info(reply);
	bits = TS_STATUS_INFO_get0_failure_info(info);
	texts = TS_STATUS_INFO_get0_text(info);

	// create object, fill with zeroes
	if ((ret = calloc(1, sizeof(struct t_reply_status))) == NULL) {
		error = "memory error";
		goto err;
	}

	// acquire status code
	ret->code = ASN1_INTEGER_get(TS_STATUS_INFO_get0_status(info));
	ret->code_text = status_map[ret->code];

	// acquire additional texts
	if ((texts != NULL) && ((cnt = sk_ASN1_UTF8STRING_num(texts)) > 0)) {
		if ((ret->additional_texts = malloc(sizeof(const char *) * (cnt + 1))) == NULL) {
			error = "memory error";
			goto err;
		}
		for (i = 0; (texts != NULL) && (i < cnt); ++i) {
			const ASN1_UTF8STRING *sa = sk_ASN1_UTF8STRING_value(texts, i);
			const char *sc = (const char*)ASN1_STRING_get0_data(sa);
#if OPENSSL_VERSION_NUMBER >= 0x40100000L
			size_t sl = ASN1_STRING_get_length(sa);
#else
			size_t sl = ASN1_STRING_length(sa);
#endif
			if ((ret->additional_texts[i] = malloc(sl + 1)) == NULL) {
				error = "memory error";
				goto err;
			}
			strncpy((char *)ret->additional_texts[i], sc, sl);
			((char *)ret->additional_texts[i])[sl] = '\0';
		}
		ret->additional_texts[cnt] = NULL;
	}

	// acquire failure bitstring
	if (bits != NULL) {
		const unsigned char *data = ASN1_STRING_get0_data(bits);
		const struct t_f_map *p;
		char *q;
		
		// get bits to hexstring
#if OPENSSL_VERSION_NUMBER >= 0x40100000L
		cnt = (int)ASN1_STRING_get_length(bits);
#else
		cnt = ASN1_STRING_length(bits);
#endif
		if ((cnt > 0) && ((2 + cnt * 2 + 1) <= SIZE_MAX)) {
			if ((ret->failures = malloc((2 + cnt * 2) + 1)) == NULL) {
				error = "memory error";
				goto err;
			}
			strcpy((char *)ret->failures, "0x");
			for (i = 0; i < cnt; ++i)
				snprintf((char *)(ret->failures + 2 + (size_t)i * 2), 3, "%02X", data[i]);
			((char *)ret->failures)[2 + cnt * 2] = '\0';
		}

		// get failure texts to single concatenated comma separated string
		for (p = failures_map; p->bit >= 0; p++) {
			if (!ASN1_BIT_STRING_get_bit(bits, p->bit))
				continue;
			cnt = (ret->failures_text != NULL) ? strlen(ret->failures_text) : 0;				
			if ((q = realloc((char *)ret->failures_text, cnt + 2 + strlen(p->text) + 1)) == NULL) {
				error = "memory error";
				goto err;
			}
			if (cnt == 0)
				*q = '\0';
			else
				strcat(q, ", ");
			strcat(q, p->text);
			ret->failures_text = q;
		}
	}

err:
	if (error != NULL) {
		reply_status_free(ret);
		set_error_string("get_reply_status: %s", error);
	}

	return ret;
}

void openssl_errs_stack_free(void) {
	free((char *)openssl_errors);
	openssl_errors = NULL;
}

static void get_openssl_errs_stack(void) {
	char *p = NULL;
	BIO *bio = NULL;
	char *data = NULL;
	long len;

	if ((bio = BIO_new(BIO_s_mem())) == NULL)
		goto err;
	ERR_print_errors(bio);
	// an empty string is not to be returned
	if ((len = BIO_get_mem_data(bio, &data)) <= 0)
		goto err;
	if ((p = realloc((char *)openssl_errors, (size_t)len + 1)) == NULL)
		goto err;
	memcpy(p, data, (size_t)len);
	p[len] = '\0';
	openssl_errors = p;

err:
	BIO_free_all(bio);
}

/* --- functions related to 'tsa_query' --- */

static ASN1_INTEGER *create_nonce (int bits) {
	ASN1_INTEGER *ret = NULL;
	int len = (bits - 1) / 8 + 1;
	BIGNUM *bn = NULL;
	unsigned char buf[32];
	const char *error = NULL;

	if (len > sizeof(buf)) {
		error = "bit length too large";
		goto err;
	}
	if (RAND_bytes(buf, len) <= 0) {
		error = "RNG failed";
		goto err;
	}

	if ((bn = BN_bin2bn(buf, len, NULL)) == NULL) {
		error = "random buffer import failed";
		goto err;
	}

	if ((ret = BN_to_ASN1_INTEGER(bn, NULL)) == NULL)
		error = "random nonce creation failed";

err:
	OPENSSL_cleanse(buf, len);
	BN_clear_free(bn);
	if (ret == NULL)
		set_error_string("create_nonce: %s", error);

	return ret;
}

static TS_REQ *create_query (const EVP_MD *md, unsigned char *digest, 
	const char *policy, int use_nonce, int add_cert
) {
	TS_REQ *ret = NULL;
	int digest_nid, digest_len;
	TS_MSG_IMPRINT *imprint = NULL;
	X509_ALGOR *algo = NULL;
	ASN1_OBJECT *policy_obj = NULL;
	ASN1_INTEGER *nonce = NULL;
	const char *error = NULL;

	// check digest and get its type and length
	if (
		(md == NULL) ||
		!(digest_len = EVP_MD_get_size(md)) || 
		!(digest_nid = EVP_MD_get_type(md))
	) {
		error = "unspecified of invalid hash algo";
		goto err;
	}

	// create new TS query
	if ((ret = TS_REQ_new()) == NULL) {
		error = "new request creation failed";
		goto err;
	}

	// set TS query version
	if (!TS_REQ_set_version(ret, 1)) {
		error = "cannot set request version";
		goto err;
	}

	// create new algo object
	if ((algo = X509_ALGOR_new()) == NULL) {
		error = "algo object creation failed";
		goto err;
	}
	if ((algo->algorithm = OBJ_nid2obj(digest_nid)) == NULL) {
		error = "cannot set algo type";
		goto err;
	}
	if ((algo->parameter = ASN1_TYPE_new()) == NULL) {
		error = "cannot create algo parm";
		goto err;
	}
	algo->parameter->type = V_ASN1_NULL;

	// set TS query message
	if ((imprint = TS_MSG_IMPRINT_new()) == NULL) {
		error = "imprint object creation failed";
		goto err;
	}
	if (!TS_MSG_IMPRINT_set_algo(imprint, algo)) {
		error = "cannot set imprint algo";
		goto err;
	}
	if (!TS_MSG_IMPRINT_set_msg(imprint, digest, digest_len)) {
		error = "cannot set imprint data";
		goto err;
	}
	if (!TS_REQ_set_msg_imprint(ret, imprint)) {
		error = "cannot load imprint";
		goto err;
	}

	// set TS query policy (if required)
	if (policy) {
		if ((policy_obj = OBJ_txt2obj(policy, 0)) == NULL) {
			error = "policy object creation failed";
			goto err;
		}
		if (!TS_REQ_set_policy_id(ret, policy_obj)) {
			error = "cannot load policy";
			goto err;
		}
	}

	// set TS query nonce (if required)
	if (use_nonce) {
	   	if (!(nonce = create_nonce(NONCE_LENGTH))) {
			error = "failed to create nonce";
			goto err;
		}
		if (!TS_REQ_set_nonce(ret, nonce)) {
			error = "cannot load nonce";
			goto err;
		}
	}

	// set TS query flag for request cert chain in response
	if (!TS_REQ_set_cert_req(ret, add_cert)) {
		error = "cannot load cert flag";
		goto err;
	}

err:
	TS_MSG_IMPRINT_free(imprint);
	X509_ALGOR_free(algo);
	ASN1_OBJECT_free(policy_obj);
	ASN1_INTEGER_free(nonce);
	if (error != NULL) {
		TS_REQ_free(ret);
		ret = NULL;
		set_error_string("create_query: %s", error);
	}

	return ret;
}

/* --- functions related to 'tsa_reply' --- */

static int conf_set_digests(TS_RESP_CTX *ctx, const char *digests) {
	int ret = 0;
	STACK_OF(CONF_VALUE) *list = NULL;
	int i;
	CONF_VALUE *val;
	const char *v;
	const EVP_MD *md;	
	
	// NULL parms return an error
	if ((ctx == NULL) || (digests == NULL))
		goto err;
	// empty digests list is ok
	if ((list = X509V3_parse_list(digests)) == NULL) {
		ret = 1;
		goto err;
	}
	// iterate through digests
	for (i = 0; i < sk_CONF_VALUE_num(list); ++i) {
		val = sk_CONF_VALUE_value(list, i);
		v = (val->value) ? val->value : val->name;
		if ((md = EVP_get_digestbyname(v)) == NULL)
			goto err;
		if (!TS_RESP_CTX_add_md(ctx, md))
			goto err;
	}
	// all done
	ret = 1;

err:
	return ret;
}

static int conf_set_policies(TS_RESP_CTX *ctx, const char *policies) {
	int ret = 0;
	STACK_OF(CONF_VALUE) *list = NULL;
	int i;
	CONF_VALUE *val;
	const char *v;
	ASN1_OBJECT *policy_obj;
	
	// NULL parms return an error
	if ((ctx == NULL) || (policies == NULL))
		goto err;
	// empty policies list is ok
	if ((list = X509V3_parse_list(policies)) == NULL) {
		ret = 1;
		goto err;
	}
	// iterate through policies
	for (i = 0; i < sk_CONF_VALUE_num(list); ++i) {
		val = sk_CONF_VALUE_value(list, i);
		v = (val->value) ? val->value : val->name;
		if ((policy_obj = OBJ_txt2obj(v, 0)) == NULL)
			goto err;
		if (!TS_RESP_CTX_add_policy(ctx, policy_obj)) {
			ASN1_OBJECT_free(policy_obj);
			goto err;
		}
		ASN1_OBJECT_free(policy_obj);
	}
	// all done
	ret = 1;

err:
	return ret;
}

static int conf_strtoint(const char *val, int *res) {
	long l;
	char *end;

	if (res == NULL)
		return 0;
	errno = 0;
	l = strtol(val, &end, 10);
	if ((errno != 0) || (*end != '\0') || (val == end))
		return 0;
	if (l < INT_MIN || l > INT_MAX)
		return 0;
	*res = (int)l;

	return 1;
}

static int conf_parse_accuracy(struct t_accuracy *acc_obj, const char *accuracy) {
	int ret = 0;
	STACK_OF(CONF_VALUE) *list = NULL;
	int i;
	CONF_VALUE *val;

	// NULL parms return an error
	if ((acc_obj == NULL) || (accuracy == NULL))
		goto err;
	// set defaults
	acc_obj->secs = 0;
	acc_obj->msecs = 0;
	acc_obj->usecs = 0;
	// empty accuracy list is ok
	if ((list = X509V3_parse_list(accuracy)) == NULL) {
		ret = 1;
		goto err;
	}
	// iterate through accuracy settings
	for (i = 0; i < sk_CONF_VALUE_num(list); ++i) {
		val = sk_CONF_VALUE_value(list, i);
		if (strcmp(val->name, "secs") == 0) { 
			if (
				(val->value != NULL) && 
				(!conf_strtoint(val->value, &acc_obj->secs) || 
					(acc_obj->secs < 0))
			)
				goto err;
		} else if (strcmp(val->name, "millisecs") == 0) { 
			if (
				(val->value != NULL) && 
				(!conf_strtoint(val->value, &acc_obj->msecs) || 
					(acc_obj->msecs < 0))
			)
				goto err;
		} else if (strcmp(val->name, "microsecs") == 0) { 
			if (
				(val->value != NULL) && 
				(!conf_strtoint(val->value, &acc_obj->usecs) || 
					(acc_obj->msecs < 0))
			)
				goto err;
		} else {
			goto err;
		}
	}

	ret = 1;

err:
	sk_CONF_VALUE_pop_free(list, X509V3_conf_free);
	
	return ret;
}

static int conf_parse_precision(const char *precision) {
	long p;

	if (precision == NULL)
		return -1;
	p = strtol(precision, NULL, 10);
	if (errno != 0) 
		return -1;
	if ((p < 0) || (p > TS_MAX_CLOCK_PRECISION_DIGITS))
		return -1;
	return (int)p;
}

static int conf_parse_flag(const char *flag) {
	const char *p = flag;

	if (p == NULL)
		return 0;
	while ((*p == ' ') && (*p != '\0')) 
		p++;
	if ((strncasecmp(p, "yes", 3)) == 0)
		return 1;
	if ((strncasecmp(p, "no", 2)) == 0)
		return 0;
	return -1;
}

static ASN1_INTEGER *ts_serial_cb(TS_RESP_CTX *ctx, void *data) {
	const char *serial_file = (const char *)data;	
	ASN1_INTEGER *serial = NULL;
	BIO *serialBIO = NULL;
	char buf[1024];
	BIGNUM *bn = NULL;
	FILE *fp;
	int fd = -1;
	int ret = 0;
#ifdef _WIN32
	serialLock lock = {0};
#else
	struct flock lock = {0};
#endif

	// open the serial file into BIO
	if ((serialBIO = BIO_new_file(serial_file, "r+")) == NULL)
		goto err;
	if (!BIO_get_fp(serialBIO, &fp))
		goto err;
	if ((fd = fileno(fp)) < 0)
		goto err;

	// lock the serial file
#ifdef _WIN32
	if (!serial_lock(&lock, serial_file))
		goto err; 
	fd = 0;
#else
	lock.l_type = F_WRLCK;
	lock.l_whence = SEEK_SET;
	lock.l_start = 0;
	lock.l_len = 0;
	while (fcntl(fd, F_SETLKW, &lock) < 0) {
		if (errno == EINTR) continue;	// signal while waiting, retry
		goto err;
	}
#endif

	// acquire current serial number
	if ((serial = ASN1_INTEGER_new()) == NULL)
		goto err;
	if (!a2i_ASN1_INTEGER(serialBIO, serial, buf, sizeof(buf))) {
		// if serial cannot be acquired then restart from 0
		ERR_clear_error();
		if (!ASN1_INTEGER_set(serial, 0))
			goto err;
	}

	// increment serial number
	if ((bn = ASN1_INTEGER_to_BN(serial, NULL)) == NULL)
		goto err;
	if (!BN_add_word(bn, 1))
		goto err;
	ASN1_INTEGER_free(serial);
	if ((serial = BN_to_ASN1_INTEGER(bn, NULL)) == NULL)
		goto err;

	// rewind BIO and write incremented serial	
	if (BIO_reset(serialBIO) > 0)
		goto err;
	if (i2a_ASN1_INTEGER(serialBIO, serial) <= 0) 
		goto err; 
	if (BIO_puts(serialBIO, "\n") <= 0) 
		goto err;

	// here we check if new serial has reached the disk 
	if (BIO_flush(serialBIO) <= 0)
		goto err;
	if (fsync(fd) < 0)
		goto err;

	ret = 1; 

err:
	if (fd >= 0) {
		// (blindly) unlock the serial file
#ifdef _WIN32
		serial_unlock(&lock);
#else
		lock.l_type = F_UNLCK;
		fcntl(fd, F_SETLK, &lock);
#endif
	}
	BIO_free_all(serialBIO);
	BN_free(bn);
	if (ret == 0) {
		ASN1_INTEGER_free(serial);
		serial = NULL;		
		TS_RESP_CTX_set_status_info(ctx, TS_STATUS_REJECTION, 
			"error during serial number generation");
		TS_RESP_CTX_add_failure_info(ctx, TS_INFO_ADD_INFO_NOT_AVAILABLE);
	}

	return serial;
}

static TS_RESP *create_reply(TS_REQ *query, 
	const char *pass, const char *key_file, const char *cert_file, const char *serial_file, 
	const char *chain_file, const char *policy
) {
	TS_RESP *ret = NULL;
	unsigned char *query_buf = NULL;
	size_t query_len;
	const EVP_MD *md;
	BIO *queryBIO = NULL;
	TS_RESP_CTX *reply_ctx = NULL;
	BIO *keyBIO = NULL;
	EVP_PKEY *key_obj = NULL;
	BIO *certBIO = NULL;
	X509 *cert_obj = NULL;
	STACK_OF(X509) *chain_obj = NULL;
	ASN1_OBJECT *policy_obj = NULL;
	const EVP_MD *cid_md;
	struct t_accuracy accuracy;
	int precision, flag, count;
	const char *error = NULL;

	// acquire query
	if (!(queryBIO = BIO_new(BIO_s_mem()))) {
		error = "BIO creation failed";
		goto err;
	}
	if (!i2d_TS_REQ_bio(queryBIO, query)) {
		error = "BIO write error";
		goto err;
	}

	// create new TS reply ctx
	if ((reply_ctx = TS_RESP_CTX_new()) == NULL) {
		error = "new reply ctx create failed";
		goto err;
	}

	// add digest algo to ctx
	if ((md = EVP_get_digestbyname(get_conf_value("signer_digest"))) == NULL) {
		error = "invalid signer digest name";
		goto err;
	}
	if (!TS_RESP_CTX_set_signer_digest(reply_ctx, md)) {
		error = "failed to set digest algo";
		goto err;
	}

	// add key to ctx
#if defined(OPENSSL_SYS_WINDOWS)
	if ((keyBIO = BIO_new_file(key_file, "rb")) == NULL) {
#else
	if ((keyBIO = BIO_new_file(key_file, "r")) == NULL) {
#endif
		error = "failed to load private key";
		goto err;
	}
	if ((key_obj = PEM_read_bio_PrivateKey(keyBIO, NULL, NULL, (char *)pass)) == NULL) {
		error = "failed to import private key";
		goto err;
	}
	if (!TS_RESP_CTX_set_signer_key(reply_ctx, key_obj)) {
		error = "failed to set private key";
		goto err;
	}

	// add signer cert to ctx
#if defined(OPENSSL_SYS_WINDOWS)
	if ((certBIO = BIO_new_file(cert_file, "rb")) == NULL) {
#else
	if ((certBIO = BIO_new_file(cert_file, "r")) == NULL) {
#endif
		error = "failed to load signer cert";
		goto err;
	}
	if ((cert_obj = PEM_read_bio_X509_AUX(certBIO, NULL, NULL, NULL)) == NULL) {
		error = "failed to import signer cert";
		goto err;
	}
	if (!TS_RESP_CTX_set_signer_cert(reply_ctx, cert_obj)) {
		error = "failed to set signer cert";
		goto err;
	}

	// add serial callback to ctx	
	TS_RESP_CTX_set_serial_cb(reply_ctx, ts_serial_cb, (char *)serial_file);

	// add chain certs to ctx
	if ((chain_obj = load_bundle_certs(chain_file)) == NULL) {
		error = "failed to import certs chain";
		goto err;
	}
	if (!TS_RESP_CTX_set_certs(reply_ctx, chain_obj)) {
		error = "failed to set certs chain";
		goto err;
	}

	// add default policy to ctx (optional), otherwise apply default from config settings
	if ((policy_obj = OBJ_txt2obj((policy == NULL) ? get_conf_value("default_policy") : policy, 0)) == NULL) {
		error = "failed to import default policy";
		goto err;
	}
	if (!TS_RESP_CTX_set_def_policy(reply_ctx, policy_obj)) {
		error = "failed to set default policy";
		goto err;
	}

	// add other policies to ctx
	if (!conf_set_policies(reply_ctx, get_conf_value("other_policies"))) {
		error = "failed to set other policies";
		goto err;
	}

	// add allowed digests to ctx
	if (!conf_set_digests(reply_ctx, get_conf_value("digests"))) {
		error = "failed to set allowed digests";
		goto err;
	}

	// add config setting 'accuracy'
	if (!conf_parse_accuracy(&accuracy, get_conf_value("accuracy"))) {
		error = "invalid conf setting 'accuracy'";
		goto err;
	}
	if (!TS_RESP_CTX_set_accuracy(reply_ctx, accuracy.secs, accuracy.msecs, accuracy.usecs)) {
		error = "failed to set 'accuracy'";
		goto err;
	}

	// add config setting 'clock_precision_digits'
	if ((precision = conf_parse_precision(get_conf_value("clock_precision_digits"))) < 0) {
		error = "invalid conf setting 'clock_precision_digits'";
		goto err;
	}
	if (!TS_RESP_CTX_set_clock_precision_digits(reply_ctx, (unsigned)precision)) {
		error = "failed to set 'ess_cert_id_digest'";
		goto err;
	}

	// add (conditionally) config setting 'ordering'
	if ((flag = conf_parse_flag(get_conf_value("ordering"))) < 0) {
		error = "invalid conf setting 'ordering'";
		goto err;
	}
	if (flag > 0) 
		TS_RESP_CTX_add_flags(reply_ctx, TS_ORDERING);

	// add (conditionally) config setting 'tsa_name'
	if ((flag = conf_parse_flag(get_conf_value("tsa_name"))) < 0) {
		error = "invalid conf setting 'tsa_name'";
		goto err;
	}
	if (flag > 0) 
		TS_RESP_CTX_add_flags(reply_ctx, TS_TSA_NAME);
	
	// add (conditionally) config setting 'ess_cert_id_chain'
	if ((flag = conf_parse_flag(get_conf_value("ess_cert_id_chain"))) < 0) {
		error = "invalid conf setting 'ess_cert_id_chain'";
		goto err;
	}
	if (flag > 0)
		TS_RESP_CTX_add_flags(reply_ctx, TS_ESS_CERT_ID_CHAIN);

	// add config setting 'ess_cert_id_alg'
	if ((cid_md = EVP_get_digestbyname((char *)get_conf_value("ess_cert_id_alg"))) == NULL) {
		error = "invalid conf setting 'ess_cert_id_alg'";
		goto err;
	}
	if (!TS_RESP_CTX_set_ess_cert_id_digest(reply_ctx, cid_md)) {
		error = "failed to set 'ess_cert_id_alg'";
		goto err;
	}

	if (!TS_RESP_CTX_set_ess_cert_id_digest(reply_ctx, cid_md)) {
		error = "failed to set 'ess_cert_id_alg'";
		goto err;
	}

	if ((ret = TS_RESP_create_response(reply_ctx, queryBIO)) == NULL) {
		error = "reply creation failed";
		goto err;
	}

err:
	if (error != NULL) {
		TS_RESP_free(ret);
		ret = NULL;
		set_error_string("create_reply: %s", error);
	}
	TS_RESP_CTX_free(reply_ctx);
	EVP_PKEY_free(key_obj);
	X509_free(cert_obj);
	sk_X509_pop_free(chain_obj, X509_free);
	ASN1_OBJECT_free(policy_obj);
	BIO_free_all(certBIO);
	BIO_free_all(keyBIO);
	BIO_free_all(queryBIO);
	OPENSSL_free(query_buf);

	return ret;
}

/* --- functions related to 'tsa_verify' --- */

static int verify_cb(int ok, X509_STORE_CTX *ctx) {
	return ok;
}

static X509_STORE *create_cert_store (const char *CAfile) {
	X509_STORE *certs = NULL;
	X509_LOOKUP *lookup = NULL;
	int ret = 0;
	const char *error = NULL;

	if ((certs = X509_STORE_new()) == NULL) {
		error = "cert store creation failed"; 
		goto err;
	}
	X509_STORE_set_verify_cb(certs, verify_cb);
	if ((lookup = X509_STORE_add_lookup(certs, X509_LOOKUP_file())) == NULL) {
		error = "failed to add lookup";
		goto err;
	}
	if (X509_LOOKUP_load_file_ex(lookup, CAfile, X509_FILETYPE_PEM, NULL, NULL) <= 0) {
		error = "failed to load CA cert";
		goto err;
	}

	ret = 1;

err:
	if (!ret) {
		X509_STORE_free(certs);
		certs = NULL;
		set_error_string("create_cert_store: %s", error);
	}

	return certs;
}

static TS_VERIFY_CTX *create_verify_ctx(int data_type, unsigned char *data, 
	size_t data_len, const char *CAfile, const char *untrusted_file
) {
	TS_VERIFY_CTX *ret = NULL;
	X509_STORE *certs_obj = NULL;
	STACK_OF(X509) *untrusted_obj = NULL;
	BIO *queryBIO = NULL;
	TS_REQ *query_obj = NULL;
	unsigned char *imprint = NULL;
	int flags = 0;
	const char *error = NULL;

	switch (data_type) {
		case _TS_VFY_QUERY:
			if (CAfile == NULL) {
				error = "missing CA cert";
				goto err;
			}
			if ((queryBIO = BIO_new(BIO_s_mem())) == NULL) {
				error = "BIO create error";
				goto err;
			}
			if (BIO_write(queryBIO, data, data_len) < 0) {
				error = "BIO write error";
				goto err;
			}
			if ((query_obj = d2i_TS_REQ_bio(queryBIO, NULL)) == NULL) {
				error = "failed to import data";
				goto err;
			}
			if ((ret = TS_REQ_to_TS_VERIFY_CTX(query_obj, NULL)) == NULL) {
				error = "failed to set data";
				goto err;
			}
			flags |= TS_VFY_SIGNATURE;
			break;
		case _TS_VFY_DIGEST:
			if ((ret = TS_VERIFY_CTX_new()) == NULL) {
				error = "verify ret creation failed";
				goto err;
			}
			if (!(imprint = OPENSSL_malloc(data_len))) {
				error = "memory error";
				goto err;
			}
			memcpy(imprint, data, data_len);
#if OPENSSL_VERSION_NUMBER >= 0x30400000L
			if (!TS_VERIFY_CTX_set0_imprint(ret, imprint, data_len)) {
#else
			if ((TS_VERIFY_CTX_set_imprint(ret, imprint, data_len)) == NULL) {
#endif
				error = "failed to set imprint";
				OPENSSL_free(imprint);
				goto err;
			}
			flags |= (TS_VFY_VERSION | TS_VFY_IMPRINT | TS_VFY_SIGNER | TS_VFY_SIGNATURE);
			break;
		default:
			error = "invalid data type";
			goto err;
	}

	if (CAfile != NULL) {
		if ((certs_obj = create_cert_store(CAfile)) == NULL) {
			error = "failed to create certs store";
			goto err;
		}
#if OPENSSL_VERSION_NUMBER >= 0x30400000L
		if (!TS_VERIFY_CTX_set0_store(ret, certs_obj)) {
#else
		if ((TS_VERIFY_CTX_set_store(ret, certs_obj)) == NULL) {
#endif
			error = "failed to set certs store";
			X509_STORE_free(certs_obj);
			goto err;
		}
		flags |= (TS_VFY_SIGNER | TS_VFY_SIGNATURE);
	}

	if (untrusted_file != NULL) {
		if ((untrusted_obj = load_bundle_certs(untrusted_file)) == NULL) {
			error = "cannot load untrusted certs";
			goto err;
		}
#if OPENSSL_VERSION_NUMBER >= 0x30400000L
		if (!TS_VERIFY_CTX_set0_certs(ret, untrusted_obj)) {
#else
		if ((TS_VERIFY_CTX_set_certs(ret, untrusted_obj)) == NULL) {
#endif
			error = "failed to set untrusted certs";
			sk_X509_pop_free(untrusted_obj, X509_free);		
			goto err;
		}
	}

	TS_VERIFY_CTX_add_flags(ret, flags);

err:
	BIO_free(queryBIO);
	if (error != NULL) {
		TS_VERIFY_CTX_free(ret);
		ret = NULL;
		set_error_string("create_verify_ctx: %s", error);
	}

	return ret;
}

/* --- helpers functions --- */

static unsigned char *tsa_query (const EVP_MD *md, unsigned char *digest, 
	const char *policy, int use_nonce, int add_cert, size_t *size
) {
	unsigned char *buf, *ret = NULL;
	TS_REQ *query_obj = NULL;
	BIO *queryBIO = NULL;
	const char *error = NULL;

	ERR_clear_error();

	if (!(query_obj = create_query(md, digest, policy, use_nonce, add_cert)))
		goto err;

	if (!(queryBIO = BIO_new(BIO_s_mem()))) {
		error = "BIO creation failed";
		goto err;
	}
	if (!i2d_TS_REQ_bio(queryBIO, query_obj)) {
		error = "BIO write error";
		goto err;
	}

	// get BIO data and bytes count, and disable release of memory on close
	*size = BIO_get_mem_data(queryBIO, &buf);
	if ((ret = malloc(*size)) == NULL) {
		error = "memory error";
		goto err;
	}
	memcpy(ret, buf, *size);

err:
	get_openssl_errs_stack();
	BIO_free_all(queryBIO);
	TS_REQ_free(query_obj);
	if (ret == NULL) {
		*size = 0;
		if (error != NULL)
			set_error_string("tsa_query: %s", error);
	}

	return ret;
}	

static unsigned char *tsa_reply (unsigned char *query, size_t query_len, 
	const char *pass, const char *key_file, const char *cert_file, 
	const char *serial_file, const char *chain_file, const char *policy, 
	size_t *size
) {
	unsigned char *buf, *ret = NULL;
	TS_REQ *query_obj = NULL;
	BIO *queryBIO = NULL;
	TS_RESP *reply_obj = NULL;
	BIO *replyBIO = NULL;
	const char *error = NULL;

	ERR_clear_error();

	if ((queryBIO = BIO_new(BIO_s_mem())) == NULL) {
		error = "BIO creation failed";
		goto err;
	}
	if (BIO_write(queryBIO, query, query_len) < 0) {
		error = "BIO write error";
		goto err;
	}
	if ((query_obj = d2i_TS_REQ_bio(queryBIO, NULL)) == NULL) {
		error = "failed to import query";
		goto err;
	}

	if ((reply_obj = create_reply(query_obj, pass, key_file, cert_file, serial_file, chain_file, policy)) == NULL)
		goto err;

	if (!(replyBIO = BIO_new(BIO_s_mem()))) {
		error = "BIO creation failed";
		goto err;
	}
	if (!i2d_TS_RESP_bio(replyBIO, reply_obj)) {
		error = "BIO write error";
		goto err;
	}

	*size = BIO_get_mem_data(replyBIO, &buf);
	if ((ret = malloc(*size)) == NULL) {
		error = "memory error";
		goto err;
	}
	memcpy(ret, buf, *size);

err:
	get_openssl_errs_stack();	
	BIO_free_all(replyBIO);
	TS_RESP_free(reply_obj);
	TS_REQ_free(query_obj);
	if (ret == NULL) {
		*size = 0;
		if (error != NULL)
			set_error_string("tsa_reply: %s", error);
	}

	return ret;
}

static int tsa_verify (unsigned char *reply, size_t reply_len, int data_type, 
	unsigned char *data, size_t data_len, const char *CAfile, 
	const char *untrusted_file
) {
	int ret = 0;
	BIO *replyBIO = NULL;
	TS_RESP *reply_obj = NULL;
	TS_VERIFY_CTX *ctx = NULL;
	const char *error = NULL;

	ERR_clear_error();

	if ((replyBIO = BIO_new(BIO_s_mem())) == NULL) {
		error = "BIO creation failed";
		goto err;
	}
	if (BIO_write(replyBIO, reply, reply_len) < 0) {
		error = "BIO write error";
		goto err;
	}
	if ((reply_obj = d2i_TS_RESP_bio(replyBIO, NULL)) == NULL) {
		error = "failed to import reply";
		goto err;
	}

	if ((ctx = create_verify_ctx(data_type, data, data_len, CAfile, untrusted_file)) == NULL) {
		error = "failed to create verify ctx";
		goto err;
	}

	ret = TS_RESP_verify_response(ctx, reply_obj);

err:
	get_openssl_errs_stack();	
	BIO_free_all(replyBIO);
	TS_VERIFY_CTX_free(ctx);
	TS_RESP_free(reply_obj);
	if (error != NULL) 
		set_error_string("tsa_verify: %s", error);

	return ret;
}

static struct t_reply_status *tsa_reply_status (unsigned char *reply, size_t reply_len) {
	struct t_reply_status *ret = NULL;
	BIO *replyBIO = NULL;
	TS_RESP *reply_obj = NULL;
	const char *error = NULL;

	ERR_clear_error();

	if ((replyBIO = BIO_new(BIO_s_mem())) == NULL) {
		error = "BIO creation failed";
		goto err;
	}
	if (BIO_write(replyBIO, reply, reply_len) < 0) {
		error = "BIO write error";
		goto err;
	}
	if ((reply_obj = d2i_TS_RESP_bio(replyBIO, NULL)) == NULL) {
		error = "failed to import reply";
		goto err;
	}

	ret = get_reply_status(reply_obj);

err:
	get_openssl_errs_stack();	
	BIO_free_all(replyBIO);
	TS_RESP_free(reply_obj);
	if (error != NULL) 
		set_error_string("tsa_reply_status: %s", error);

	return ret;
}

/* -- local XS functions -- */

static void exit_cleanup(pTHX_ void *arg) {
	error_string_free();
	openssl_errs_stack_free();
}

static const char *_get_scalar_string(pTHX_ const char *name) {
	SV *sv = get_sv(name, 0);
	if ((sv == NULL) || !SvOK(sv)) {
		set_error_string("the conf value '%s' is invalid or undefined\n", name);
		return NULL;
	}
	return SvPV_nolen(sv);
}

static const char *_get_config_string(pTHX_ const char *key) {
	HV *hv;
	SV **sv;
	SV *href = get_sv("Crypt::OpenSSL::TS::openssl_config", 0);

	if ((href == NULL) || !SvROK(href) || (SvTYPE(SvRV(href)) != SVt_PVHV)) {
		set_error_string("the config is missing or not an hashref\n");
		return NULL;
	}
	hv = (HV *)SvRV(href);
	sv = hv_fetch(hv, key, (I32)strlen(key), 0);
	if ((sv != NULL) && SvOK(*sv))
		return SvPV_nolen(*sv);
	else
		return NULL;
}

static int import_conf_values(pTHX) {
	int ret = 0;
	int i;
	const char *conf_value;
	HV *hv;
	SV **sv;
	SV *href = get_sv("Crypt::OpenSSL::TS::openssl_config", 0);

	// get config hash
	if ((href == NULL) || !SvROK(href) || (SvTYPE(SvRV(href)) != SVt_PVHV)) {
		set_error_string("the config is missing or not an hashref\n");
		goto err;
	}
	hv = (HV *)SvRV(href);

	// iterate though conf values and fetch their values from config hash;
	// they must exist, not be undef, and be a scalar (not a ref of some kind)
	for (i = 0; i < sizeof(conf)/sizeof(struct t_conf_item); i++) {
		if (
			((sv = hv_fetch(hv, conf[i].name, (I32)strlen(conf[i].name), 0)) == NULL) || 
			!SvOK(*sv) || 
			SvROK(*sv)
		) {
			set_error_string("missing or invalid config value '%s'", conf[i].name);
			goto err;
		}
		conf[i].value = SvPV_nolen(*sv);
	}
	ret = 1;
	
err:
	return ret;
}

static int store_to_hash(pTHX_ HV *hv, const char *key, SV *value) {
	if (!hv_store(hv, key, (I32)strlen(key), value, 0)) {
		// store failed, so decrement SV count to mark it for disposal
		SvREFCNT_dec(value);
		set_error_string("cannot store an hash item");
		return 0;
	}
	return 1;
}

/* --- public Perl functions --- */

MODULE = Crypt::OpenSSL::TS	PACKAGE = Crypt::OpenSSL::TS
PROTOTYPES: DISABLE

BOOT:
	if (OpenSSL_version_num() < 0x30000000L)
		croak("OpenSSL 3.0 or later is required to run this module\n");
	call_atexit(exit_cleanup, NULL);

 # -- proto: SV *query(digest, [ nonce, cert, policy, alg ]);
SV*
query(digest, ...)
	SV *digest
PREINIT:
	unsigned char *digest_buf;
	size_t digest_len;
	int nonce = _TS_NONCE;
	int cert = _TS_CERT;
	const char *policy = NULL;
	const char *alg = "sha256";
	const EVP_MD *md;
	unsigned char *query_buf = NULL;
	size_t query_len;
INIT:
	if ((items > 0) && SvOK(digest))
		digest_buf = (unsigned char *)SvPVbyte(digest, digest_len);
	if ((items > 1) && SvOK(ST(1)))
		nonce = (SvIV(ST(1)) != 0) ? _TS_NONCE : _TS_NONONCE;
	if ((items > 2) && SvOK(ST(2)))
		cert = (SvIV(ST(2)) != 0) ? _TS_CERT : _TS_NOCERT;
	if ((items > 3) && SvOK(ST(3)))
		policy = (const char *)SvPVbyte_nolen(ST(3));
	if ((items > 4) && SvOK(ST(4)))
		alg = (const char *)SvPV_nolen(ST(4));
CODE:
	// clear errors
	error_string_free();
	openssl_errs_stack_free();
	// parms checking
	if (items < 1) {
		set_error_string("not enough parms");
		goto err;
	}
	if (!SvOK(digest)) {
		set_error_string("no digest specified");
		goto err;
	}
	if ((md = EVP_get_digestbyname(alg)) == NULL) {
		set_error_string("invalid hashing algorithm");
		goto err;
	}
	if (digest_len != EVP_MD_size(md)) {
		set_error_string("invalid hash length");
		goto err;
	}
	// run!
	if ((query_buf = tsa_query(
		md, 
		digest_buf, 
		policy, 
		nonce, 
		cert, 
		&query_len
	)) == NULL)
		goto err;

	// all done
	RETVAL = newSVpv((const char *)query_buf, query_len);
	goto done;

 err:
	RETVAL = newSV(0);
 done:
	free(query_buf);
OUTPUT:
	RETVAL

 # -- proto: SV *reply(query, serial, pass, inkey, signer, chain, [ policy ])
SV*
reply(query, serial, pass, inkey, signer, chain, ...)
	SV *query
	SV *serial
	SV *pass
	SV *inkey
	SV *signer
	SV *chain
PREINIT:
	unsigned char *query_buf;
	size_t query_len;
	const char *policy = NULL;
	unsigned char *reply_buf = NULL;
	size_t reply_len;
INIT:
	if ((items > 0) && SvOK(query))
		query_buf = (unsigned char *)SvPVbyte(query, query_len);
	if ((items > 6) && SvOK(ST(6)))
		policy = (const char *)SvPVbyte_nolen(ST(6));
CODE:
	// clear errors
	error_string_free();
	openssl_errs_stack_free();
	// parms checking
	if (items < 6) {
		set_error_string("not enough parms");
		goto err;
	}
	if (!SvOK(query)) {
		set_error_string("no query specified");
		goto err;
	}
	if (!SvOK(serial)) {
		set_error_string("no serial specified");
		goto err;
	}
	if (!SvOK(pass)) {
		set_error_string("no pass specified");
		goto err;
	}
	if (!SvOK(inkey)) {
		set_error_string("no inkey specified");
		goto err;
	}
	if (!SvOK(signer)) {
		set_error_string("no signer specified");
		goto err;
	}
	if (!SvOK(chain)) {
		set_error_string("no chain specified");
		goto err;
	}
	// acquire OpenSSL config values
	if (!import_conf_values(aTHX))
		goto err;
	// run!
	if ((reply_buf = tsa_reply(
		query_buf, 
		query_len,
		(const char *)SvPVbyte_nolen(pass),
		(const char *)SvPVbyte_nolen(inkey),
		(const char *)SvPVbyte_nolen(signer),
		(const char *)SvPVbyte_nolen(serial),
		(const char *)SvPVbyte_nolen(chain),
		policy,
		&reply_len
	)) == NULL)
		goto err;

	// all done
	RETVAL = newSVpv((const char *)reply_buf, reply_len);
	goto done;
	
 err:
	RETVAL = newSV(0);
 done:
	free(reply_buf);
OUTPUT:
	RETVAL

 # -- proto: IV verify(reply, type, data, cafile, [ untrusted ]); 
IV
verify(reply, type, data, cafile, ...)
	SV *reply
	SV *type
	SV *data
	SV *cafile
PREINIT:
	unsigned char *reply_buf;
	STRLEN reply_len;
	int data_type;
	unsigned char *data_buf;
	STRLEN data_len;
	const char *ca_file;
	const char *un_file = NULL;
	int ret = 0;
INIT:
	if ((items > 0) && SvOK(reply))
		reply_buf = (unsigned char *)SvPVbyte(reply, reply_len);
	if ((items > 1) && SvOK(type))
		data_type = (looks_like_number(type)) ? (int)SvIV(type) : -1;
	if ((items > 2) && SvOK(data))
		data_buf = (unsigned char *)SvPVbyte(data, data_len);
	if ((items > 3) && SvOK(cafile))
		ca_file = (const char *)SvPVbyte_nolen(cafile);
	if ((items > 4) && SvOK(ST(4)))
		un_file = (const char *)SvPVbyte_nolen(ST(4));
CODE:
	// clear errors
	error_string_free();
	openssl_errs_stack_free();
	// parms checking
	if (items < 4) {
		set_error_string("not enough parms");
		goto err;
	}
	if (!SvOK(reply)) {
		set_error_string("no reply specified");
		goto err;
	}
	if (!SvOK(type)) {
		set_error_string("no data type specified");
		goto err;
	}
	if (!SvOK(data)) {
		set_error_string("no data specified");
		goto err;
	}
	if (!SvOK(cafile)) {
		set_error_string("no cafile specified");
		goto err;
	}
	// run!
	ret = tsa_verify(
		reply_buf,
		reply_len,
		data_type,
		data_buf,
		data_len,
		ca_file,
		un_file
	);

	// all done
 err:
	RETVAL = ret;
OUTPUT:
	RETVAL

 # -- proto: SV *reply_status(reply)
SV*
reply_status(reply)
	SV *reply
PREINIT:
	unsigned char *reply_buf;
	size_t reply_len;
	struct t_reply_status *status = NULL;
	SV *hrefSV;
	HV *statusHV;
	SV *valSV;
INIT:
	if ((items > 0) && SvOK(reply))
		reply_buf = (unsigned char *)SvPVbyte(reply, reply_len);
CODE:
	// clear errors
	error_string_free();
	openssl_errs_stack_free();
	// parms checking
	if (items < 1) {
		set_error_string("not enough parms");
		goto err;
	}
	if (!SvOK(reply)) {
		set_error_string("no reply specified");
		goto err;
	}
	// run!
	if ((status = tsa_reply_status(
		reply_buf, 
		reply_len
	)) == NULL) {
		hrefSV = newSV(0);
		goto err;
	}

	// acquire reply status
	hrefSV = newRV_noinc((SV *)newHV());
	statusHV = (HV *)SvRV(hrefSV);
	// acquire status->code
	valSV = newSViv((IV)status->code);
	if (!store_to_hash(aTHX_ statusHV, "status_code", valSV))
		goto err;
	// acquire status->code_text
	if (status->code_text != NULL) {
		valSV = newSVpv(status->code_text, 0);
		if (!store_to_hash(aTHX_ statusHV, "status", valSV))
			goto err;
	}
	// acquire status->additional_texts
	if (status->additional_texts != NULL) {
		AV *atexts = newAV();
		const char **p;

		for (p = status->additional_texts; *p; p++)
			av_push(atexts, newSVpv(*p, 0));
		valSV = newRV_noinc((SV *)atexts);
		if (!store_to_hash(aTHX_ statusHV, "status_descr", valSV))
			goto err;
	}
	// acquire status->failures
	if (status->failures != NULL) {
		valSV = newSVpv(status->failures, 0);
		if (!store_to_hash(aTHX_ statusHV, "failure_bitmap", valSV))
			goto err;
	}
	// acquire status->failures_text
	if (status->failures_text != NULL) {
		valSV = newSVpv(status->failures_text, 0);
		if (!store_to_hash(aTHX_ statusHV, "failure_info", valSV))
			goto err;
	}

	// all done
	RETVAL = hrefSV;
	goto done;

 err:
	RETVAL = newSV(0);
 done:
	reply_status_free(status);
OUTPUT:
	RETVAL

 # -- proto: SV *openssl_get_errors()
SV *
openssl_get_errors()
CODE:
	if (openssl_errors == NULL)
		RETVAL = newSV(0);
	else
		RETVAL = newSVpv(openssl_errors, 0);
	openssl_errs_stack_free();
OUTPUT:
	RETVAL

 # -- proto: SV *get_error()
SV *
get_error()
CODE:
	if (error_string == NULL) {
		RETVAL = newSV(0);
	} else {
		RETVAL = newSVpv(error_string, 0);
	}
OUTPUT:
	RETVAL
