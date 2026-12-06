pipeline {
    agent { label 'wps3' }
    options {
        disableConcurrentBuilds()
        timeout(time: 20, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '25'))
    }
    triggers { pollSCM('H/5 * * * *') }
    stages {
        stage('Test') {
            steps {
                sh 'bash deploy/test-wps3.sh'
            }
            post {
                always { junit testResults: 'build/cloud-tests.xml', allowEmptyResults: true }
            }
        }
        stage('Deploy production') {
            when { expression { fileExists('/etc/aipacebar-deploy.ready') } }
            steps {
                sh 'bash deploy/jenkins-deploy.sh'
            }
        }
    }
}
