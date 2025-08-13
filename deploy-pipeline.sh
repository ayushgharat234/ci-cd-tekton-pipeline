#!/bin/bash

# Tekton CI/CD Pipeline Deployment Script for GKE Microservices
# This script installs the flexible, service-agnostic pipeline infrastructure

set -e

echo "🚀 Deploying Flexible Tekton CI/CD Pipeline for GKE Microservices..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

# Check if kubectl is installed
if ! command -v kubectl &> /dev/null; then
    print_error "kubectl is not installed. Please install kubectl first."
    exit 1
fi

# Check if gcloud is installed
if ! command -v gcloud &> /dev/null; then
    print_warning "gcloud CLI is not installed. GCR authentication will need to be configured manually."
    GCLOUD_AVAILABLE=false
else
    GCLOUD_AVAILABLE=true
    print_status "gcloud CLI found"
fi

# Check if we can connect to the cluster
if ! kubectl cluster-info &> /dev/null; then
    print_error "Cannot connect to Kubernetes cluster. Please check your kubeconfig."
    exit 1
fi

# Get cluster info
CLUSTER_NAME=$(kubectl config current-context)
print_info "Connected to cluster: $CLUSTER_NAME"

# Create namespace
print_status "Creating cicd namespace..."
kubectl create namespace cicd --dry-run=client -o yaml | kubectl apply -f -

# Create service account
print_status "Creating pipeline service account..."
kubectl create serviceaccount pipeline -n cicd --dry-run=client -o yaml | kubectl apply -f -

# Configure GCR authentication
print_status "Configuring GCR authentication..."

if [ "$GCLOUD_AVAILABLE" = true ]; then
    # Get current project
    PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
    if [ -n "$PROJECT_ID" ]; then
        print_info "Using GCP project: $PROJECT_ID"
        
        GCR_SA_NAME="tekton-pipeline-gcr-puller"
        GCR_SA_EMAIL="${GCR_SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

        print_status "Ensuring a dedicated Service Account for GCR access exists..."
        if ! gcloud iam service-accounts describe "${GCR_SA_EMAIL}" --project "${PROJECT_ID}" &> /dev/null; then
            print_info "Creating Service Account: ${GCR_SA_NAME}"
            gcloud iam service-accounts create "${GCR_SA_NAME}" --display-name="Tekton Pipeline GCR Puller" --project "${PROJECT_ID}"
        fi

        print_status "Ensuring Service Account has 'Storage Object Viewer' role for GCR..."
        gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
            --member="serviceAccount:${GCR_SA_EMAIL}" \
            --role="roles/storage.objectViewer" --condition=None > /dev/null
        
        print_status "Creating a temporary key for the Service Account..."
        gcloud iam service-accounts keys create ./gcr-sa-key.json --iam-account="${GCR_SA_EMAIL}" --project "${PROJECT_ID}"
        
        # Create a robust, long-lived image pull secret using the SA key
        print_status "Creating/updating 'gcr-secret' using the Service Account key..."
        kubectl create secret docker-registry gcr-secret \
            --docker-server=gcr.io \
            --docker-username=_json_key \
            --docker-password="$(cat ./gcr-sa-key.json)" \
            --docker-email="sa@example.com" \
            -n cicd --dry-run=client -o yaml | kubectl apply -f - --overwrite
        
        # Patch the pipeline service account to use the secret
        kubectl patch serviceaccount pipeline -n cicd \
            -p '{"imagePullSecrets": [{"name": "gcr-secret"}]}' --dry-run=client -o yaml | kubectl apply -f -
        
        print_status "Robust GCR authentication configured using a dedicated Service Account."
        rm ./gcr-sa-key.json
    else
        print_warning "No GCP project configured. Please run: gcloud config set project [PROJECT_ID]"
        print_warning "GCR authentication will need to be configured manually"
    fi
else
    print_warning "Please configure GCR authentication manually:"
    echo ""
    echo "1. Create a service account key file"
    echo "2. Create the secret:"
    echo "   kubectl create secret docker-registry gcr-secret \\"
    echo "     --docker-server=gcr.io \\"
    echo "     --docker-username=_json_key \\"
    echo "     --docker-password=\"\$(cat /path/to/service-account-key.json)\" \\"
    echo "     --docker-email=your-email@example.com \\"
    echo "     -n cicd"
    echo ""
    echo "3. Patch the service account:"
    echo "   kubectl patch serviceaccount pipeline -n cicd \\"
    echo "     -p '{\"imagePullSecrets\": [{\"name\": \"gcr-secret\"}]}'"
    echo ""
fi

# Apply Tekton resources
print_status "Applying Tekton tasks..."
kubectl apply -f infra/tekton/tasks/

print_status "Applying Tekton pipeline..."
kubectl apply -f infra/tekton/pipelines/

print_status "Applying Tekton triggers..."
kubectl apply -f infra/tekton/triggers/

# Wait for resources to be ready
print_status "Waiting for resources to be ready..."
kubectl wait --for=condition=ready pod -l eventlistener=microservice-ci -n cicd --timeout=300s

# Get the external IP for the event listener service
print_status "Getting external IP for webhook endpoint..."
EXTERNAL_IP=""
TIMEOUT=60
COUNTER=0

while [ -z "$EXTERNAL_IP" ] && [ $COUNTER -lt $TIMEOUT ]; do
    EXTERNAL_IP=$(kubectl get service el-microservice-ci -n cicd -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)
    if [ -z "$EXTERNAL_IP" ]; then
        EXTERNAL_IP=$(kubectl get service el-microservice-ci -n cicd -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null)
    fi
    sleep 2
    COUNTER=$((COUNTER + 2))
done

if [ -z "$EXTERNAL_IP" ]; then
    print_warning "Could not get external IP. The service might still be provisioning."
    print_warning "You can check the status with: kubectl get service el-microservice-ci -n cicd"
else
    print_status "Webhook endpoint: http://$EXTERNAL_IP:80"
fi

# Check pipeline status
print_status "Checking pipeline status..."
kubectl get pipeline -n cicd
kubectl get task -n cicd
kubectl get eventlistener -n cicd

print_status "✅ Flexible Pipeline deployment completed!"
echo ""
echo "🎯 Key Features:"
echo "   • Service-agnostic pipeline that detects changes automatically"
echo "   • Supports api-gateway, task-service, worker-service, notification-service"
echo "   • No YAML duplication - single pipeline for all services"
echo ""
echo "📋 Next steps:"
echo "1. Configure webhook in the gke-microservices repository pointing to: http://$EXTERNAL_IP:80"
echo "2. Ensure the gke-microservices repository has the correct structure:"
echo "   - api-gateway/, task-service/, worker-service/, notification-service/"
echo "   - Each service with Dockerfile and charts/[service-name]/ directory"
echo "3. Push code to any service directory to trigger the pipeline"
echo "4. The pipeline will automatically detect which service changed and deploy only that service"
echo ""
echo "🔍 Monitor the pipeline with:"
echo "   kubectl get pipelineruns -n cicd"
echo "   kubectl get taskruns -n cicd"
echo "   kubectl get all -n default"
echo ""
echo "🧠 Service Detection Examples:"
echo "   • Changes in api-gateway/ → Deploys API Gateway only"
echo "   • Changes in task-service/ → Deploys Task Service only"
echo "   • Changes in charts/worker-service/ → Deploys Worker Service only"
echo ""
echo "🌐 GKE-specific commands:"
if [ "$GCLOUD_AVAILABLE" = true ] && [ -n "$PROJECT_ID" ]; then
    echo "   gcloud container images list --repository=gcr.io/$PROJECT_ID"
    echo "   gcloud container clusters get-credentials $CLUSTER_NAME --region=[REGION]"
fi
echo ""
echo "📚 For more information, see the README.md file"
