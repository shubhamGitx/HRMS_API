namespace hrmsAPI.MODEL.Payroll;

public class PayMatrixLevelModel
{
    public string LevelCode { get; set; } = "";
    public long NextCellNo { get; set; }
}

public class PayMatrixModel
{
    public long PayMatrixId { get; set; }
    public string LevelCode { get; set; } = "";
    public int CellNo { get; set; }
    public decimal SanctionedAmount { get; set; }
    public DateTime EffectiveFrom { get; set; }
    public DateTime? EffectiveTo { get; set; }
}

public class PayMatrixRevisionRequest
{
    public decimal NewAmount { get; set; }
    public DateTime NewEffectiveFrom { get; set; }
}
