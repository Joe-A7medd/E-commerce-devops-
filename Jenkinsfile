pipeline {
  agent any

  environment {
    REGISTRY = 'yousefzz/nova-ecommerce'
    IMAGE_TAG = "${BUILD_NUMBER}"
    KUBECONFIG = credentials('ecommerce-kubeconfig')
  }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    stage('Build images') {
      steps {
        sh '''
          set -eu
          docker build -t "$REGISTRY:web-$IMAGE_TAG" services/web
          docker build -t "$REGISTRY:product-$IMAGE_TAG" services/product
          docker build -t "$REGISTRY:user-$IMAGE_TAG" services/user
          docker build -t "$REGISTRY:order-$IMAGE_TAG" services/order
          docker build -t "$REGISTRY:payment-$IMAGE_TAG" services/payment
          docker build -t "$REGISTRY:search-$IMAGE_TAG" services/search
        '''
      }
    }

    stage('Push images') {
      steps {
        withCredentials([usernamePassword(credentialsId: 'dockerhub', usernameVariable: 'DOCKER_USER', passwordVariable: 'DOCKER_PASSWORD')]) {
          sh '''
            set -eu
            echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USER" --password-stdin
            for service in web product user order payment search; do
              docker push "$REGISTRY:$service-$IMAGE_TAG"
            done
            docker logout
          '''
        }
      }
    }

    stage('Deploy') {
      steps {
        withCredentials([
          string(credentialsId: 'postgres-user', variable: 'POSTGRES_USER'),
          string(credentialsId: 'postgres-password', variable: 'POSTGRES_PASSWORD'),
          string(credentialsId: 'postgres-db', variable: 'POSTGRES_DB'),
          string(credentialsId: 'rds-host', variable: 'POSTGRES_HOST'),
          string(credentialsId: 'jwt-secret', variable: 'JWT_SECRET')
        ]) {
          sh '''
            set -eu
            kubectl apply -f k8s/00-namespace.yaml
            kubectl -n ecommerce create secret generic ecommerce-secrets \\
              --from-literal=POSTGRES_HOST="$POSTGRES_HOST" \\
              --from-literal=POSTGRES_USER="$POSTGRES_USER" \\
              --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \\
              --from-literal=POSTGRES_DB="$POSTGRES_DB" \\
              --from-literal=JWT_SECRET="$JWT_SECRET" \\
              --dry-run=client -o yaml | kubectl apply -f -
            kubectl apply -f k8s/04-product.yaml
            kubectl apply -f k8s/05-user.yaml
            kubectl apply -f k8s/06-order.yaml
            kubectl apply -f k8s/07-payment.yaml
            kubectl apply -f k8s/08-search.yaml
            kubectl apply -f k8s/09-web.yaml
            kubectl apply -f k8s/10-ingress.yaml
            kubectl -n ecommerce set image deployment/web web="$REGISTRY:web-$IMAGE_TAG"
            kubectl -n ecommerce set image deployment/product product="$REGISTRY:product-$IMAGE_TAG"
            kubectl -n ecommerce set image deployment/user user="$REGISTRY:user-$IMAGE_TAG"
            kubectl -n ecommerce set image deployment/order order="$REGISTRY:order-$IMAGE_TAG"
            kubectl -n ecommerce set image deployment/payment payment="$REGISTRY:payment-$IMAGE_TAG"
            kubectl -n ecommerce set image deployment/search search="$REGISTRY:search-$IMAGE_TAG"
          '''
        }
      }
    }

    stage('Verify rollout') {
      steps {
        sh '''
          set -eu
          for deployment in web product user order payment search; do
            kubectl -n ecommerce rollout status deployment/$deployment --timeout=180s
          done
        '''
      }
    }
  }

  post {
    failure {
      sh '''
        for deployment in web product user order payment search; do
          kubectl -n ecommerce rollout undo deployment/$deployment || true
        done
      '''
    }
    always {
      sh 'docker image prune -f || true'
    }
  }
}
