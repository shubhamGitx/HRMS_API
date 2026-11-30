using hrmsAPI.DAL.Payroll;
using hrmsAPI.MODEL.Payroll;

namespace HRMSAPI.BAL.Payroll;

public class PayMatrixBAL(PayMatrixDAL dal)
{
    public Task<List<PayMatrixModel>> GetAll() => dal.GetAll();
    public Task<List<PayMatrixLevelModel>> GetLevels() => dal.GetLevels();
    public Task<PayMatrixModel?> Get(long id) => dal.Get(id);
    public async Task<long> Create(PayMatrixModel model)
    {
        Validate(model);
        var level = (await dal.GetLevels()).FirstOrDefault(x => string.Equals(x.LevelCode, model.LevelCode.Trim(), StringComparison.OrdinalIgnoreCase));
        if (level == null || level.NextCellNo != model.CellNo)
            throw new ArgumentException("The next cell has changed. Reload the form and try again.");
        model.LevelCode = level.LevelCode;
        return await dal.Create(model);
    }
    public Task<long> Revise(long id, PayMatrixRevisionRequest model)
    {
        if (model.NewAmount <= 0 || model.NewEffectiveFrom == default) throw new ArgumentException("Enter a valid amount and effective date.");
        return dal.Revise(id, model);
    }
    private static void Validate(PayMatrixModel model)
    {
        if (string.IsNullOrWhiteSpace(model.LevelCode) || model.LevelCode.Trim().Length > 20 || model.CellNo <= 0 || model.SanctionedAmount <= 0 || model.EffectiveFrom == default || model.EffectiveTo < model.EffectiveFrom)
            throw new ArgumentException("Enter a valid level, cell, amount and effective dates.");
    }
}
