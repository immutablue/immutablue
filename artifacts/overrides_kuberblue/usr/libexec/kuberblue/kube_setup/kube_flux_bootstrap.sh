#!/bin/bash
# kube_flux_bootstrap.sh
#
# Bootstraps Flux CD after the cluster is ready.
# Run after kube_post_install.sh (requires kubeconfig in place).
#
# If gitops.enabled is false, installs Flux CRDs and controllers only
# (passive install — no GitOps reconciliation yet).
# If gitops.enabled is true, performs a full bootstrap against the configured repo.
#
# Run by first_boot.sh as root with KUBECONFIG set.
set -euxo pipefail

source /usr/libexec/kuberblue/variables.sh

if ! command -v flux &>/dev/null; then
    echo "ERROR: flux CLI not found. Is it installed?"
    exit 1
fi

GITOPS_ENABLED="$(kuberblue_gitops_enabled)"
FLUX_NS="$(kuberblue_config_get gitops.yaml .gitops.namespace "flux-system")"

if [[ "${GITOPS_ENABLED}" == "true" ]]; then
    REPO_URL="$(kuberblue_config_get gitops.yaml .gitops.repo.url "")"
    REPO_BRANCH="$(kuberblue_config_get gitops.yaml .gitops.repo.branch "main")"
    REPO_PATH="$(kuberblue_config_get gitops.yaml .gitops.repo.path "clusters/my-cluster")"
    AUTH_SECRET="$(kuberblue_config_get gitops.yaml .gitops.auth_secret "flux-git-auth")"

    # Validate required fields
    if [[ -z "${REPO_URL}" ]] || [[ "${REPO_URL}" == "null" ]]; then
        echo "ERROR: gitops.repo.url not configured. Set it in /etc/kuberblue/gitops.yaml"
        exit 1
    fi
    if [[ "${REPO_BRANCH}" == "null" ]]; then
        REPO_BRANCH="main"
    fi
    if [[ "${REPO_PATH}" == "null" ]]; then
        REPO_PATH="clusters/my-cluster"
    fi
    if [[ "${AUTH_SECRET}" == "null" ]]; then
        AUTH_SECRET="flux-git-auth"
    fi

    echo "Bootstrapping Flux against ${REPO_URL} (${REPO_BRANCH}:${REPO_PATH})"

    flux_cmd=(
        flux bootstrap git
        "--url=${REPO_URL}"
        "--branch=${REPO_BRANCH}"
        "--path=${REPO_PATH}"
        "--secret-name=${AUTH_SECRET}"
        "--namespace=${FLUX_NS}"
        "--components-extra=image-reflector-controller,image-automation-controller"
        "--toleration-keys=node-role.kubernetes.io/control-plane"
        --silent
    )

    # Bootstrap clones and pushes from here, so it needs the credentials
    # itself; the secret alone only serves the controllers. Read them from it.
    # Tracing is off: these are keys and passwords.
    { set +x; } 2>/dev/null
    auth_field () {
        kubectl get secret "${AUTH_SECRET}" --namespace="${FLUX_NS}" \
            -o "jsonpath={.data.${1}}" | base64 --decode
    }
    if ! kubectl get secret "${AUTH_SECRET}" --namespace="${FLUX_NS}" > /dev/null; then
        echo "ERROR: secret ${FLUX_NS}/${AUTH_SECRET} not found. Create it first, e.g. from" >&2
        echo "/etc/kuberblue/manifests/ (see 'Automatic Bootstrap' in the GitOps docs)." >&2
        exit 1
    fi
    case "${REPO_URL}" in
        ssh://*)
            key_dir="$(mktemp -d)"
            trap 'rm -rf -- "${key_dir}"' EXIT
            ( umask 0077; auth_field identity > "${key_dir}/identity" )
            if [[ ! -s "${key_dir}/identity" ]]; then
                echo "ERROR: secret ${AUTH_SECRET} has no 'identity' (SSH private key)" >&2
                exit 1
            fi
            flux_cmd+=("--private-key-file=${key_dir}/identity")
            ;;
        https://*)
            git_username="$(auth_field username)"
            # flux reads GIT_PASSWORD, which keeps it off the command line.
            GIT_PASSWORD="$(auth_field password)"
            if [[ -z "${git_username}" ]] || [[ -z "${GIT_PASSWORD}" ]]; then
                echo "ERROR: secret ${AUTH_SECRET} needs 'username' and 'password'" >&2
                exit 1
            fi
            export GIT_PASSWORD
            flux_cmd+=("--username=${git_username}" --token-auth)
            ;;
        *)
            echo "ERROR: gitops.repo.url must start with ssh:// or https://" >&2
            exit 1
            ;;
    esac

    "${flux_cmd[@]}"
    unset GIT_PASSWORD
    set -x
else
    # Passive install: install Flux without bootstrapping a repo
    echo "Installing Flux (passive — no GitOps repo configured)"
    flux install \
        --namespace="${FLUX_NS}" \
        --components-extra=image-reflector-controller,image-automation-controller \
        --toleration-keys=node-role.kubernetes.io/control-plane
fi

# Wait for Flux controllers to be ready
echo "Waiting for Flux controllers to be ready..."
kubectl wait --for=condition=available \
    --timeout=120s \
    -n "${FLUX_NS}" \
    deployment/source-controller \
    deployment/kustomize-controller \
    deployment/helm-controller \
    deployment/notification-controller

echo "Flux is ready."
