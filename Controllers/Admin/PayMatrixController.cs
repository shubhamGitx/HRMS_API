using HRMSAPI.BAL.Payroll;
using hrmsAPI.MODEL.Payroll;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Npgsql;

namespace hrmsAPI.Controllers.Admin;

[ApiController]
[Authorize]
[Route("api/pay-matrix")]
public class PayMatrixController(PayMatrixBAL bal) : ControllerBase
{
    [HttpGet("GetLevelCode_paymatrix")]
    public async Task<IActionResult> GetLevelCodePaymatrix() => Ok(new { success = true, data = await bal.GetLevels() });

    [HttpGet]
    public async Task<IActionResult> GetAll() => Ok(new { success = true, data = await bal.GetAll() });

    [HttpGet("{id:long}")]
    public async Task<IActionResult> Get(long id)
    {
        var item = await bal.Get(id);
        return item is null ? NotFound(new { success = false, message = "Pay matrix record not found." }) : Ok(new { success = true, data = item });
    }

    [HttpGet("search")]
    public async Task<IActionResult> Search(string? levelCode, int? cellNo, DateTime? effectiveDate)
    {
        var items = await bal.GetAll();
        var filtered = items.Where(x => (string.IsNullOrWhiteSpace(levelCode) || x.LevelCode.Contains(levelCode, StringComparison.OrdinalIgnoreCase)) && (!cellNo.HasValue || x.CellNo == cellNo) && (!effectiveDate.HasValue || (x.EffectiveFrom.Date <= effectiveDate.Value.Date && (!x.EffectiveTo.HasValue || x.EffectiveTo.Value.Date >= effectiveDate.Value.Date))));
        return Ok(new { success = true, data = filtered });
    }

    [HttpGet("summary")]
    public async Task<IActionResult> Summary()
    {
        var items = await bal.GetAll();
        var today = DateTime.Today;
        return Ok(new { success = true, data = new { totalPayLevels = items.Select(x => x.LevelCode).Distinct(StringComparer.OrdinalIgnoreCase).Count(), activeMatrixCells = items.Count(x => x.EffectiveFrom.Date <= today && (!x.EffectiveTo.HasValue || x.EffectiveTo.Value.Date >= today)) } });
    }

    [HttpPost]
    public Task<IActionResult> Create(PayMatrixModel model) => Execute(async () => { var id = await bal.Create(model); return Ok(new { success = true, payMatrixId = id, message = "Pay matrix added successfully." }); });

    [HttpPost("{id:long}/revise")]
    public Task<IActionResult> Revise(long id, PayMatrixRevisionRequest model) => Execute(async () => { var newId = await bal.Revise(id, model); return Ok(new { success = true, newPayMatrixId = newId, message = "Pay matrix revised successfully." }); });

    private async Task<IActionResult> Execute(Func<Task<IActionResult>> operation)
    {
        try { return await operation(); }
        catch (ArgumentException ex) { return BadRequest(new { success = false, message = ex.Message }); }
        catch (PostgresException ex) when (ex.SqlState == "P0001" || ex.SqlState == PostgresErrorCodes.UniqueViolation || ex.SqlState == PostgresErrorCodes.CheckViolation)
        { return BadRequest(new { success = false, message = ex.MessageText }); }
    }
}
