# asm-ingressgateway

## How to use


```yaml
clusterName: "my-gke-cluster1"
```

```sh
helm repo add aeg-iac https://aeg-iac.github.io/helm/

helm template -n asm-ingress-global global-gateway aeg-iac/asm-ingressgateway -f myvalue.yaml

helm upgrade -i -n asm-ingress-global global-gateway aeg-iac/asm-ingressgateway -f myvalue.yaml
```


## Release

### 1.2611.0

* Init
