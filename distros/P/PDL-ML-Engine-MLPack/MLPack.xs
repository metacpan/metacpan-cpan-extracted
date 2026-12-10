#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "pdl.h"
#include "pdlcore.h"

#include "mlpack_bridge.h"

static Core* PDL;
static SV*   CoreSV;

MODULE = PDL::ML::Engine::MLPack    PACKAGE = PDL::ML::Engine::MLPack

PROTOTYPES: DISABLE

BOOT:
{
    CoreSV = get_sv("PDL::SHARE", FALSE);
    if (!CoreSV) {
        croak("PDL::ML::Engine::MLPack requires PDL::Core to be loaded first");
    }
    PDL = INT2PTR(Core*, SvIV(CoreSV));
    if (PDL->Version != PDL_CORE_VERSION) {
        croak("PDL::ML::Engine::MLPack needs to be recompiled against the newly installed PDL");
    }
}

const char*
mlpack_version()
CODE:
    RETVAL = pdl_mlpack_version();
OUTPUT:
    RETVAL

void
_xs_linear_regression(SV* x_sv, SV* y_sv, double lambda)
PPCODE:
    pdl* px = PDL->SvPDLV(x_sv);
    pdl* py = PDL->SvPDLV(y_sv);
    PDL->make_physical(px);
    PDL->make_physdims(px);
    PDL->make_physical(py);
    PDL->make_physdims(py);

    if (px->datatype != PDL_D || px->ndims != 2) {
        croak("linear_regression requires a 2D double (n_features x n_samples) ndarray");
    }
    if (py->datatype != PDL_D || py->ndims != 1) {
        croak("linear_regression requires a 1D double (n_samples) response ndarray");
    }

    int64_t n_features = (int64_t)px->dims[0];
    int64_t n_samples  = (int64_t)px->dims[1];
    if (n_features <= 0 || n_samples <= 0) {
        croak("linear_regression requires n_features > 0 and n_samples > 0");
    }
    if ((int64_t)py->dims[0] != n_samples) {
        croak("linear_regression response length (%ld) must match n_samples (%ld)",
              (long)py->dims[0], (long)n_samples);
    }

    pdl* params_pdl = PDL->pdlnew();
    params_pdl->datatype = PDL_D;
    PDL_Indx pdims[1] = { (PDL_Indx)(n_features + 1) };
    PDL->setdims(params_pdl, pdims, 1);
    PDL->allocdata(params_pdl);

    pdl* preds_pdl = PDL->pdlnew();
    preds_pdl->datatype = PDL_D;
    PDL_Indx ydims[1] = { (PDL_Indx)n_samples };
    PDL->setdims(preds_pdl, ydims, 1);
    PDL->allocdata(preds_pdl);

    if (!pdl_mlpack_linear_regression(
            (const double*)px->data, n_features, n_samples,
            (const double*)py->data, lambda,
            (double*)params_pdl->data, (double*)preds_pdl->data)) {
        croak("PDL::ML::Engine::MLPack linear_regression failed: %s", pdl_mlpack_last_error());
    }

    SV* sv_params = sv_2mortal(newSV(0));
    SV* sv_preds  = sv_2mortal(newSV(0));
    PDL->SetSV_PDL(sv_params, params_pdl);
    PDL->SetSV_PDL(sv_preds, preds_pdl);

    EXTEND(SP, 2);
    PUSHs(sv_params);
    PUSHs(sv_preds);

void
_xs_kmeans(SV* x_sv, int k)
PPCODE:
    pdl* px = PDL->SvPDLV(x_sv);
    PDL->make_physical(px);
    PDL->make_physdims(px);

    if (px->datatype != PDL_D || px->ndims != 2) {
        croak("kmeans requires a 2D double (n_features x n_samples) ndarray");
    }

    int64_t n_features = (int64_t)px->dims[0];
    int64_t n_samples  = (int64_t)px->dims[1];
    if (n_features <= 0 || n_samples <= 0) {
        croak("kmeans requires n_features > 0 and n_samples > 0");
    }
    if (k <= 0 || (int64_t)k > n_samples) {
        croak("kmeans requires 0 < k <= n_samples (got k=%d, n_samples=%ld)", k, (long)n_samples);
    }
    if ((size_t)n_features > SIZE_MAX / (size_t)k / sizeof(double)) {
        croak("kmeans centroid buffer size overflow");
    }

    pdl* assign_pdl = PDL->pdlnew();
    assign_pdl->datatype = PDL_LL;
    PDL_Indx adims[1] = { (PDL_Indx)n_samples };
    PDL->setdims(assign_pdl, adims, 1);
    PDL->allocdata(assign_pdl);

    pdl* cent_pdl = PDL->pdlnew();
    cent_pdl->datatype = PDL_D;
    PDL_Indx cdims[2] = { (PDL_Indx)n_features, (PDL_Indx)k };
    PDL->setdims(cent_pdl, cdims, 2);
    PDL->allocdata(cent_pdl);

    if (!pdl_mlpack_kmeans(
            (const double*)px->data, n_features, n_samples, (int64_t)k,
            (int64_t*)assign_pdl->data, (double*)cent_pdl->data)) {
        croak("PDL::ML::Engine::MLPack kmeans failed: %s", pdl_mlpack_last_error());
    }

    SV* sv_a = sv_2mortal(newSV(0));
    SV* sv_c = sv_2mortal(newSV(0));
    PDL->SetSV_PDL(sv_a, assign_pdl);
    PDL->SetSV_PDL(sv_c, cent_pdl);

    EXTEND(SP, 2);
    PUSHs(sv_a);
    PUSHs(sv_c);

IV
_xs_lr_new(double lambda)
CODE:
    pdl_mlpack_lr* h = pdl_mlpack_lr_new(lambda);
    if (!h) {
        croak("PDL::ML::Engine::MLPack _xs_lr_new failed: %s", pdl_mlpack_last_error());
    }
    RETVAL = PTR2IV(h);
OUTPUT:
    RETVAL

void
_xs_lr_free(IV ptr)
CODE:
    if (ptr) {
        pdl_mlpack_lr_free(INT2PTR(pdl_mlpack_lr*, ptr));
    }

void
_xs_lr_fit(IV ptr, SV* x_sv, SV* y_sv)
CODE:
    pdl_mlpack_lr* h = INT2PTR(pdl_mlpack_lr*, ptr);
    if (!h) croak("PDL::ML::Engine::MLPack: null estimator handle");
    pdl* px = PDL->SvPDLV(x_sv);
    pdl* py = PDL->SvPDLV(y_sv);
    PDL->make_physical(px);
    PDL->make_physdims(px);
    PDL->make_physical(py);
    PDL->make_physdims(py);

    if (px->datatype != PDL_D || px->ndims != 2) {
        croak("fit requires a 2D double (n_features x n_samples) ndarray");
    }
    if (py->datatype != PDL_D || py->ndims != 1) {
        croak("fit requires a 1D double (n_samples) response ndarray");
    }
    int64_t n_features = (int64_t)px->dims[0];
    int64_t n_samples  = (int64_t)px->dims[1];
    if (n_features <= 0 || n_samples <= 0) {
        croak("fit requires n_features > 0 and n_samples > 0");
    }
    if ((int64_t)py->dims[0] != n_samples) {
        croak("fit response length (%ld) must match n_samples (%ld)",
              (long)py->dims[0], (long)n_samples);
    }
    if (!pdl_mlpack_lr_fit(h, (const double*)px->data, n_features, n_samples, (const double*)py->data)) {
        croak("PDL::ML::Engine::MLPack fit failed: %s", pdl_mlpack_last_error());
    }

SV*
_xs_lr_predict(IV ptr, SV* x_sv)
CODE:
    pdl_mlpack_lr* h = INT2PTR(pdl_mlpack_lr*, ptr);
    if (!h) croak("PDL::ML::Engine::MLPack: null estimator handle");
    pdl* px = PDL->SvPDLV(x_sv);
    PDL->make_physical(px);
    PDL->make_physdims(px);

    if (px->datatype != PDL_D || px->ndims != 2) {
        croak("predict requires a 2D double (n_features x n_samples) ndarray");
    }
    int64_t n_features = (int64_t)px->dims[0];
    int64_t n_samples  = (int64_t)px->dims[1];
    if (n_features <= 0 || n_samples <= 0) {
        croak("predict requires n_features > 0 and n_samples > 0");
    }

    pdl* preds_pdl = PDL->pdlnew();
    preds_pdl->datatype = PDL_D;
    PDL_Indx ydims[1] = { (PDL_Indx)n_samples };
    PDL->setdims(preds_pdl, ydims, 1);
    PDL->allocdata(preds_pdl);

    if (!pdl_mlpack_lr_predict(h, (const double*)px->data, n_features, n_samples, (double*)preds_pdl->data)) {
        croak("PDL::ML::Engine::MLPack predict failed: %s", pdl_mlpack_last_error());
    }
    SV* sv_preds = newSV(0);
    PDL->SetSV_PDL(sv_preds, preds_pdl);
    RETVAL = sv_preds;
OUTPUT:
    RETVAL

int
_xs_lr_save(IV ptr, const char* path)
CODE:
    pdl_mlpack_lr* h = INT2PTR(pdl_mlpack_lr*, ptr);
    if (!h) croak("PDL::ML::Engine::MLPack: null estimator handle");
    if (!pdl_mlpack_lr_save(h, path)) {
        croak("PDL::ML::Engine::MLPack save failed: %s", pdl_mlpack_last_error());
    }
    RETVAL = 1;
OUTPUT:
    RETVAL

IV
_xs_lr_load(const char* path)
CODE:
    pdl_mlpack_lr* h = pdl_mlpack_lr_load(path);
    if (!h) {
        croak("PDL::ML::Engine::MLPack load failed: %s", pdl_mlpack_last_error());
    }
    RETVAL = PTR2IV(h);
OUTPUT:
    RETVAL
