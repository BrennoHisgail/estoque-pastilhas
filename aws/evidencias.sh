#!/usr/bin/env bash
#
# Junta num arquivo de texto a configuracao da infraestrutura implantada,
# para o relatorio: ambiente do Beanstalk, configuracoes, instancias, Security
# Groups, saude do load balancer e eventos. A senha do banco e omitida.
#
# Uso:  bash aws/evidencias.sh
# Gera: aws/dist/evidencias-AAAAMMDD-HHMM.txt (e mostra na tela)

set -euo pipefail
source "$(dirname "$0")/comum.sh"

conferir_credenciais >/dev/null
vpc_padrao
mkdir -p "$DIST"
SAIDA="$DIST/evidencias-$(date +%Y%m%d-%H%M).txt"

secao() { printf '\n\n===== %s =====\n' "$*"; }

{
    echo "Evidencias da implantacao - $(date '+%d/%m/%Y %H:%M') - regiao $AWS_DEFAULT_REGION"

    secao "Ambiente do Elastic Beanstalk"
    awsc elasticbeanstalk describe-environments --application-name "$APP" --environment-names "$AMBIENTE" \
        --no-include-deleted --query 'Environments[0].{Nome:EnvironmentName,URL:CNAME,Status:Status,Saude:Health,EstadoSaude:HealthStatus,Plataforma:SolutionStackName,Versao:VersionLabel,Atualizado:DateUpdated}' \
        --output table

    secao "Configuracao do ambiente (sem a senha do banco)"
    awsc elasticbeanstalk describe-configuration-settings --application-name "$APP" --environment-name "$AMBIENTE" \
        --query "ConfigurationSettings[0].OptionSettings[?(Namespace=='aws:elasticbeanstalk:application:environment' && OptionName!='DB_PASSWORD') || (Namespace=='aws:autoscaling:asg' && (OptionName=='MinSize' || OptionName=='MaxSize')) || (Namespace=='aws:autoscaling:trigger' && contains(['MeasureName','UpperThreshold','LowerThreshold'], OptionName)) || (Namespace=='aws:elasticbeanstalk:environment' && contains(['EnvironmentType','LoadBalancerType','ServiceRole'], OptionName)) || (Namespace=='aws:elasticbeanstalk:environment:process:default' && contains(['HealthCheckPath','Port'], OptionName)) || (Namespace=='aws:ec2:instances' && OptionName=='InstanceTypes') || (Namespace=='aws:autoscaling:launchconfiguration' && contains(['IamInstanceProfile','SecurityGroups','DisableIMDSv1'], OptionName)) || (Namespace=='aws:elasticbeanstalk:command' && OptionName=='DeploymentPolicy') || (Namespace=='aws:ec2:vpc' && contains(['VPCId','Subnets','AssociatePublicIpAddress','ELBScheme'], OptionName))].[Namespace,OptionName,Value]" \
        --output table

    secao "Recursos criados pelo Beanstalk"
    awsc elasticbeanstalk describe-environment-resources --environment-name "$AMBIENTE" \
        --query 'EnvironmentResources.{Instancias:Instances[].Id,AutoScaling:AutoScalingGroups[].Name,LoadBalancer:LoadBalancers[].Name,LaunchTemplates:LaunchTemplates[].Id}' \
        --output json

    secao "Saude de cada instancia da aplicacao"
    awsc elasticbeanstalk describe-instances-health --environment-name "$AMBIENTE" --attribute-names All \
        --query 'InstanceHealthList[].{Instancia:InstanceId,Zona:AvailabilityZone,Saude:HealthStatus,Tipo:InstanceType,Requisicoes:ApplicationMetrics.RequestCount}' \
        --output table || true

    secao "Saude dos alvos no load balancer (Target Group)"
    LB="$(awsc elasticbeanstalk describe-environment-resources --environment-name "$AMBIENTE" \
        --query 'EnvironmentResources.LoadBalancers[0].Name' --output text)"
    if [ "$LB" != "None" ]; then
        for tg in $(awsc elbv2 describe-target-groups --load-balancer-arn "$LB" --query 'TargetGroups[].TargetGroupArn' --output text); do
            awsc elbv2 describe-target-groups --target-group-arns "$tg" \
                --query 'TargetGroups[0].{TargetGroup:TargetGroupName,Porta:Port,HealthCheck:HealthCheckPath,Codigos:Matcher.HttpCode}' --output table
            awsc elbv2 describe-target-health --target-group-arn "$tg" \
                --query 'TargetHealthDescriptions[].{Alvo:Target.Id,Porta:Target.Port,Estado:TargetHealth.State}' --output table
        done
        awsc elbv2 describe-load-balancers --load-balancer-arns "$LB" \
            --query 'LoadBalancers[0].{DNS:DNSName,Esquema:Scheme,Tipo:Type,Zonas:AvailabilityZones[].ZoneName}' --output json
    fi

    secao "Instancias EC2 do projeto"
    awsc ec2 describe-instances --filters "Name=vpc-id,Values=$VPC" "Name=instance-state-name,Values=pending,running,stopped" \
        --query 'Reservations[].Instances[].{Nome:Tags[?Key==`Name`]|[0].Value,Id:InstanceId,Tipo:InstanceType,Estado:State.Name,Zona:Placement.AvailabilityZone,IpPrivado:PrivateIpAddress,IpPublico:PublicIpAddress}' \
        --output table

    secao "Security Groups e regras de entrada"
    for nome in "$SG_APP" "$SG_BANCO"; do
        awsc ec2 describe-security-groups --filters "Name=group-name,Values=$nome" "Name=vpc-id,Values=$VPC" \
            --query 'SecurityGroups[0].{Nome:GroupName,Id:GroupId,Descricao:Description,Entrada:IpPermissions[].{Porta:ToPort,Protocolo:IpProtocol,Origens:IpRanges[].CidrIp,GruposOrigem:UserIdGroupPairs[].GroupId}}' \
            --output json
    done
    echo "Grupos criados pelo proprio Beanstalk (load balancer e instancias):"
    awsc ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" "Name=tag:elasticbeanstalk:environment-name,Values=$AMBIENTE" \
        --query 'SecurityGroups[].{Nome:GroupName,Id:GroupId,Descricao:Description,Entrada:IpPermissions[].{Porta:ToPort,Origens:IpRanges[].CidrIp,GruposOrigem:UserIdGroupPairs[].GroupId}}' \
        --output json

    secao "Versoes publicadas"
    awsc elasticbeanstalk describe-application-versions --application-name "$APP" \
        --query 'ApplicationVersions[].{Versao:VersionLabel,Criada:DateCreated,Status:Status}' --output table

    secao "Ultimos eventos do ambiente"
    awsc elasticbeanstalk describe-events --application-name "$APP" --environment-name "$AMBIENTE" --max-records 25 \
        --query 'Events[].[EventDate,Severity,Message]' --output text
} 2>&1 | tee "$SAIDA"

echo
echo "Salvo em $SAIDA"
