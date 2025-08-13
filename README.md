# Tekton CI/CD Pipeline for GKE Microservices

This repository contains a **flexible, service-agnostic** Tekton CI/CD pipeline designed to automatically build, test, and deploy any of the four microservices from the **gke-microservices** GitHub repository to **Google Kubernetes Engine (GKE)**.

## 🚀 Key Features

- **Service-Agnostic**: Automatically detects which microservice was changed and deploys only that service
- **Smart Detection**: Uses CEL interceptor to analyze webhook payload and determine service changes
- **No Duplication**: Single pipeline handles all four microservices without YAML duplication
- **Flexible**: Works with any service structure following the established pattern

## 🏗️ Microservices Architecture

The `gke-microservices` repository contains:

```
┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐
│   API Gateway   │───▶│  Task Service   │───▶│     Redis       │
│     :9090       │    │     :8080       │    │  (Master/Slave) │
└─────────────────┘    └─────────────────┘    └─────────────────┘
         │                        │                        │
         │                        │                        ▼
         ▼                        ▼              ┌─────────────────┐
┌─────────────────┐    ┌─────────────────┐      │ Worker Service  │
│   External      │    │  Notification   │◀─────│     (Queue      │
│   Client        │    │   Service       │      │   Processor)    │
│                 │    │     :8083       │      └─────────────────┘
└─────────────────┘    └─────────────────┘
```

### Services Supported

1. **API Gateway** (`api-gateway`) - Port 9090, LoadBalancer service
2. **Task Service** (`task-service`) - Port 8080, ClusterIP service  
3. **Worker Service** (`worker-service`) - Background task processor
4. **Notification Service** (`notification-service`) - Port 8083, ClusterIP service

## 🔄 How It Works

### 1. Smart Service Detection
When code is pushed to the `gke-microservices` repository:

1. **Webhook Triggered**: GitHub sends webhook to Tekton EventListener
2. **Service Detection**: CEL interceptor analyzes changed files to determine which service was modified
3. **Dynamic Parameterization**: Pipeline parameters are automatically set based on the detected service
4. **Targeted Deployment**: Only the changed service is built and deployed

### 2. Service Detection Logic

The pipeline automatically detects service changes by analyzing:

```yaml
# Examples of what triggers each service:
api-gateway:     # Changes in api-gateway/, charts/api-gateway/
task-service:    # Changes in task-service/, charts/task-service/
worker-service:  # Changes in worker-service/, charts/worker-service/
notification-service: # Changes in notification-service/, charts/notification-service/
```

### 3. Pipeline Flow

```
Git Push → Webhook → Service Detection → PipelineRun → Tasks Execution
    ↓
1. Clone gke-microservices Repository
2. Build Docker Image for Detected Service
3. Push to Google Container Registry (GCR)
4. Scan Image for Vulnerabilities
5. Deploy to GKE with Service-Specific Helm Chart
```

## 📋 Pipeline Parameters

The pipeline dynamically sets these parameters based on the detected service:

| Parameter | Description | Auto-Set Value |
|-----------|-------------|----------------|
| `service-name` | Microservice name | Detected from webhook (api-gateway, task-service, etc.) |
| `repo-url` | Git repository URL | `https://github.com/[owner]/gke-microservices.git` |
| `revision` | Git branch/commit | Webhook payload (main, feature-branch, etc.) |
| `image` | GCR image name | `gcr.io/[owner]/[service-name]:[commit-hash]` |
| `chart-path` | Helm chart path | `charts/[service-name]` |
| `namespace` | K8s namespace | `default` |
| `values-file` | Values file path | `charts/[service-name]/values.yaml` |

## 🛠️ Installation

1. **Create the namespace:**
```bash
kubectl create namespace cicd
```

2. **Apply the Tekton resources:**
```bash
kubectl apply -f infra/tekton/tasks/
kubectl apply -f infra/tekton/pipelines/
kubectl apply -f infra/tekton/triggers/
kubectl apply -f infra/tekton/interceptors/
```

3. **Create the service account:**
```bash
kubectl create serviceaccount pipeline -n cicd
```

4. **Configure GCR authentication:**
```bash
# Create a secret with GCR credentials
kubectl create secret docker-registry gcr-secret \
  --docker-server=gcr.io \
  --docker-username=_json_key \
  --docker-password="$(cat /path/to/service-account-key.json)" \
  --docker-email=your-email@example.com \
  -n cicd

# Patch the pipeline service account to use the secret
kubectl patch serviceaccount pipeline -n cicd \
  -p '{"imagePullSecrets": [{"name": "gcr-secret"}]}'
```

## 🚀 Usage

### Automatic Trigger (Recommended)

1. **Configure webhook in the gke-microservices repository:**
   - URL: `http://your-gke-cluster-ip:80`
   - Events: Push, Pull Request
   - Content type: `application/json`

2. **The pipeline will automatically:**
   - Detect which service was changed
   - Build only that service's Docker image
   - Deploy only that service to GKE

### Manual Execution

```bash
# Deploy a specific service manually
kubectl create -f - <<EOF
apiVersion: tekton.dev/v1beta1
kind: PipelineRun
metadata:
  name: manual-run-$(date +%s)
  namespace: cicd
spec:
  pipelineRef:
    name: microservice-ci-pipeline
  params:
  - name: service-name
    value: "api-gateway"
  - name: repo-url
    value: "https://github.com/your-org/gke-microservices"
  - name: image
    value: "gcr.io/your-project/api-gateway:latest"
  - name: chart-path
    value: "charts/api-gateway"
  - name: namespace
    value: "default"
  - name: values-file
    value: "charts/api-gateway/values.yaml"
  workspaces:
  - name: shared-workspace
    emptyDir: {}
EOF
```

## 🔍 Service Detection Examples

### Example 1: API Gateway Changes
```bash
# Files changed: api-gateway/main.go, charts/api-gateway/values.yaml
# Pipeline automatically detects: service-name = "api-gateway"
# Result: Only API Gateway is built and deployed
```

### Example 2: Task Service Changes
```bash
# Files changed: task-service/Dockerfile, charts/task-service/templates/deployment.yaml
# Pipeline automatically detects: service-name = "task-service"
# Result: Only Task Service is built and deployed
```

### Example 3: Multiple Service Changes
```bash
# Files changed: charts/api-gateway/, charts/task-service/
# Pipeline detects: service-name = "api-gateway" (first match)
# Result: API Gateway is built and deployed
# Note: For multiple services, consider separate commits or manual triggers
```

## 🏗️ Repository Structure Requirements

Your `gke-microservices` repository must follow this structure:

```
gke-microservices/
├── api-gateway/
│   ├── Dockerfile
│   ├── src/
│   └── charts/
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
├── task-service/
│   ├── Dockerfile
│   ├── src/
│   └── charts/
├── worker-service/
│   ├── Dockerfile
│   ├── src/
│   └── charts/
├── notification-service/
│   ├── Dockerfile
│   ├── src/
│   └── charts/
└── README.md
```

## 🔧 Customization

### Adding New Services

1. **Create service directory** with Dockerfile and charts
2. **Update interceptor** in `infra/tekton/triggers/interceptor.yaml`
3. **Follow naming convention**: `service-name/` and `charts/service-name/`

### Modifying Detection Logic

Edit `infra/tekton/triggers/interceptor.yaml` to change how services are detected:

```yaml
# Example: Add a new service
} else if (allChanges.has('new-service/') || allChanges.has('charts/new-service/')) {
  'new-service'
```

## 🐛 Troubleshooting

### Common Issues

1. **Service not detected:**
   - Check file paths in webhook payload
   - Verify interceptor configuration
   - Check interceptor logs

2. **Wrong service deployed:**
   - Review detection logic in interceptor
   - Check webhook payload structure
   - Verify file paths in repository

3. **Pipeline fails:**
   - Check service-specific Dockerfile exists
   - Verify Helm chart structure
   - Check GCR authentication

### Debug Commands

```bash
# Check pipeline status
kubectl get pipelineruns -n cicd

# View pipeline logs
kubectl logs -f pipelinerun/[run-name] -n cicd

# Check interceptor logs
kubectl logs -f deployment/tekton-triggers-core-interceptors -n tekton-pipelines

# Check webhook payload
kubectl logs -f deployment/el-microservice-ci-listener -n cicd
```

## 🔒 Security Considerations

- Image vulnerability scanning with Trivy
- Secure Docker builds with Kaniko
- GKE service account permissions
- Non-root container execution
- Network policies for service communication

## 📊 Monitoring

- **Pipeline Execution**: Tekton Dashboard
- **Service Health**: GKE service endpoints (`/health`, `/readiness`)
- **Deployment Status**: `kubectl get all -n default`
- **Image Registry**: GCR console and CLI

## 🆘 Support

For issues or questions:
1. Check the troubleshooting section
2. Review interceptor detection logic
3. Verify repository structure
4. Check pipeline logs and webhook payloads
5. Ensure service-specific Helm charts exist
