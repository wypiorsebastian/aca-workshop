using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace InventoryApi.Services;

public class ProductsApiHealthCheck : IHealthCheck
{
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly string _productsApiBaseUrl;

    public ProductsApiHealthCheck(IHttpClientFactory httpClientFactory, string productsApiBaseUrl)
    {
        _httpClientFactory = httpClientFactory;
        _productsApiBaseUrl = productsApiBaseUrl;
    }

    public async Task<HealthCheckResult> CheckHealthAsync(
        HealthCheckContext context,
        CancellationToken cancellationToken = default)
    {
        try
        {
            var client = _httpClientFactory.CreateClient("health-check");
            client.Timeout = TimeSpan.FromSeconds(5);
            var response = await client.GetAsync($"{_productsApiBaseUrl}/health", cancellationToken);

            return response.IsSuccessStatusCode
                ? HealthCheckResult.Healthy("ProductsApi is reachable")
                : HealthCheckResult.Unhealthy($"ProductsApi returned {response.StatusCode}");
        }
        catch (Exception ex)
        {
            return HealthCheckResult.Unhealthy($"ProductsApi is unreachable: {ex.Message}");
        }
    }
}
