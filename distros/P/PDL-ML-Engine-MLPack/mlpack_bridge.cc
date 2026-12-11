#include "mlpack_bridge.h"

#define MLPACK_CORE_STB_STB_HPP
#define MLPACK_CORE_DATA_LOAD_IMAGE_HPP
#define MLPACK_CORE_DATA_SAVE_IMAGE_HPP
#define MLPACK_CORE_DATA_IMAGE_RESIZE_CROP_HPP
#define MLPACK_CORE_DATA_IMAGE_BOUNDING_BOX_HPP
#if defined(__has_include)
#  if __has_include(<mlpack/core/audio/audio.hpp>) && !__has_include(<mlpack/core/audio/bundled/dr_mp3.h>) && !__has_include(<dr_mp3.h>)
#    define MLPACK_CORE_AUDIO_AUDIO_HPP
#    define MLPACK_CORE_DATA_LOAD_AUDIO_HPP
#    define MLPACK_CORE_DATA_SAVE_AUDIO_HPP
#    define MLPACK_CORE_DATA_LOAD_IMPL_HPP
#    define MLPACK_CORE_DATA_SAVE_IMPL_HPP
     namespace mlpack { class AudioOptions; }
#  endif
#endif
#include <mlpack/core.hpp>
#include <mlpack/methods/linear_regression/linear_regression.hpp>
#include <mlpack/methods/kmeans/kmeans.hpp>
#if defined(MLPACK_VERSION_MAJOR) && (MLPACK_VERSION_MAJOR >= 4)
#include <cereal/archives/binary.hpp>
#endif

#include <cstring>
#include <exception>
#include <fstream>
#include <string>

#if !defined(MLPACK_VERSION_MAJOR) || (MLPACK_VERSION_MAJOR < 4)
using PdlLinearRegression = mlpack::regression::LinearRegression;
using PdlKMeans           = mlpack::kmeans::KMeans<>;
#elif (MLPACK_VERSION_MAJOR == 4 && MLPACK_VERSION_MINOR < 5)
using PdlLinearRegression = mlpack::LinearRegression;
using PdlKMeans           = mlpack::KMeans<>;
#else
using PdlLinearRegression = mlpack::LinearRegression<>;
using PdlKMeans           = mlpack::KMeans<>;
#endif

static thread_local std::string g_last_error;
static std::string g_version_str;

extern "C" const char* pdl_mlpack_last_error(void) {
    return g_last_error.c_str();
}

extern "C" const char* pdl_mlpack_version(void) {
    if (g_version_str.empty()) {
        g_version_str = mlpack::util::GetVersion();
    }
    return g_version_str.c_str();
}

extern "C" int pdl_mlpack_linear_regression(
    const double* x_data,
    int64_t       n_features,
    int64_t       n_samples,
    const double* y_data,
    double        lambda,
    double*       out_params,
    double*       out_preds
) {
    try {
        arma::mat X(const_cast<double*>(x_data), n_features, n_samples, false, true);
        arma::rowvec y(const_cast<double*>(y_data), n_samples, false, true);

        PdlLinearRegression lr(X, y, lambda);
        const arma::vec& params = lr.Parameters();
        std::memcpy(out_params, params.memptr(), static_cast<size_t>(params.n_elem) * sizeof(double));

        arma::rowvec preds;
        lr.Predict(X, preds);
        std::memcpy(out_preds, preds.memptr(), static_cast<size_t>(preds.n_elem) * sizeof(double));
        return 1;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return 0;
    }
}

extern "C" int pdl_mlpack_kmeans(
    const double* x_data,
    int64_t       n_features,
    int64_t       n_samples,
    int64_t       k,
    int64_t*      out_assignments,
    double*       out_centroids
) {
    try {
        arma::mat X(const_cast<double*>(x_data), n_features, n_samples, false, true);
        arma::Row<size_t> assignments;
        arma::mat centroids;

        PdlKMeans km;
        km.Cluster(X, static_cast<size_t>(k), assignments, centroids);

        for (int64_t i = 0; i < n_samples; ++i) {
            out_assignments[i] = static_cast<int64_t>(assignments[i]);
        }
        std::memcpy(out_centroids, centroids.memptr(), static_cast<size_t>(n_features * k) * sizeof(double));
        return 1;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return 0;
    }
}

struct pdl_mlpack_lr {
    PdlLinearRegression model;
    double lambda;
    bool   fitted;
    explicit pdl_mlpack_lr(double l) : lambda(l), fitted(false) {}
};

extern "C" pdl_mlpack_lr* pdl_mlpack_lr_new(double lambda) {
    try {
        return new pdl_mlpack_lr(lambda);
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return nullptr;
    }
}

extern "C" void pdl_mlpack_lr_free(pdl_mlpack_lr* h) {
    delete h;
}

extern "C" int pdl_mlpack_lr_fit(
    pdl_mlpack_lr* h,
    const double*  x_data,
    int64_t        n_features,
    int64_t        n_samples,
    const double*  y_data
) {
    if (!h) {
        g_last_error = "Null MLPack estimator handle";
        return 0;
    }
    try {
        arma::mat X(const_cast<double*>(x_data), n_features, n_samples, false, true);
        arma::rowvec y(const_cast<double*>(y_data), n_samples, false, true);
        h->model = PdlLinearRegression(X, y, h->lambda);
        h->fitted = true;
        return 1;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return 0;
    }
}

extern "C" int pdl_mlpack_lr_predict(
    pdl_mlpack_lr* h,
    const double*  x_data,
    int64_t        n_features,
    int64_t        n_samples,
    double*        out_preds
) {
    if (!h) {
        g_last_error = "Null MLPack estimator handle";
        return 0;
    }
    if (!h->fitted) {
        g_last_error = "Estimator has not been fitted";
        return 0;
    }
    try {
        const arma::vec& params = h->model.Parameters();
        if (static_cast<int64_t>(params.n_elem) != n_features + 1) {
            g_last_error = "Feature dimension mismatch between fitted model and X_test";
            return 0;
        }
        arma::mat X(const_cast<double*>(x_data), n_features, n_samples, false, true);
        arma::rowvec preds;
        h->model.Predict(X, preds);
        std::memcpy(out_preds, preds.memptr(), static_cast<size_t>(preds.n_elem) * sizeof(double));
        return 1;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return 0;
    }
}

extern "C" int pdl_mlpack_lr_save(pdl_mlpack_lr* h, const char* path) {
    if (!h || !path) {
        g_last_error = "Null handle or path";
        return 0;
    }
    if (!h->fitted) {
        g_last_error = "Cannot save unfitted estimator";
        return 0;
    }
    try {
        std::ofstream ofs(path, std::ios::binary);
        if (!ofs) {
            g_last_error = std::string("Cannot open file for writing: ") + path;
            return 0;
        }
#if defined(MLPACK_VERSION_MAJOR) && (MLPACK_VERSION_MAJOR >= 4)
        cereal::BinaryOutputArchive ar(ofs);
        ar(cereal::make_nvp("linear_regression", h->model));
#else
        double lam = h->model.Lambda();
        unsigned char icpt = h->model.Intercept() ? 1 : 0;
        ofs.write(reinterpret_cast<const char*>(&lam), sizeof(lam));
        ofs.write(reinterpret_cast<const char*>(&icpt), sizeof(icpt));
        if (!h->model.Parameters().save(ofs, arma::arma_binary)) {
            g_last_error = std::string("Failed writing parameters to: ") + path;
            return 0;
        }
#endif
        return 1;
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return 0;
    }
}

extern "C" pdl_mlpack_lr* pdl_mlpack_lr_load(const char* path) {
    if (!path) {
        g_last_error = "Null path";
        return nullptr;
    }
    try {
        std::ifstream ifs(path, std::ios::binary);
        if (!ifs) {
            g_last_error = std::string("Cannot open file for reading: ") + path;
            return nullptr;
        }
        auto* h = new pdl_mlpack_lr(0.0);
        try {
#if defined(MLPACK_VERSION_MAJOR) && (MLPACK_VERSION_MAJOR >= 4)
            cereal::BinaryInputArchive ar(ifs);
            ar(cereal::make_nvp("linear_regression", h->model));
#else
            double lam = 0.0;
            unsigned char icpt = 1;
            ifs.read(reinterpret_cast<char*>(&lam), sizeof(lam));
            ifs.read(reinterpret_cast<char*>(&icpt), sizeof(icpt));
            arma::vec params;
            if (!ifs || !params.load(ifs, arma::arma_binary)) {
                throw std::runtime_error(std::string("Failed reading parameters from: ") + path);
            }
            h->model.Lambda() = lam;
            h->model.Parameters() = std::move(params);
#endif
            h->lambda = h->model.Lambda();
            h->fitted = true;
            return h;
        } catch (...) {
            delete h;
            throw;
        }
    } catch (const std::exception& e) {
        g_last_error = e.what();
        return nullptr;
    }
}
