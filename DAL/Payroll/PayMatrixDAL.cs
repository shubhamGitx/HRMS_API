using Dapper;
using Npgsql;
using hrmsAPI.MODEL.Payroll;

namespace hrmsAPI.DAL.Payroll;

public class PayMatrixDAL(IConfiguration configuration)
{
    private NpgsqlConnection OpenConnection() => new(configuration.GetConnectionString("HrmsDatabase"));
    private const string Columns = "pay_matrix_id AS \"PayMatrixId\", level_code AS \"LevelCode\", cell_no AS \"CellNo\", sanctioned_amount AS \"SanctionedAmount\", effective_from AS \"EffectiveFrom\", effective_to AS \"EffectiveTo\"";

    public async Task<List<PayMatrixLevelModel>> GetLevels()
    {
        await using var connection = OpenConnection();
        return (await connection.QueryAsync<PayMatrixLevelModel>(@"SELECT l.level_code AS ""LevelCode"", COALESCE(MAX(m.cell_no), 0)::bigint + 1 AS ""NextCellNo""
            FROM payroll.m_pay_matrix_levels l
            LEFT JOIN payroll.m_pay_matrix m ON upper(btrim(m.level_code)) = upper(btrim(l.level_code))
            GROUP BY l.level_code ORDER BY l.level_code")).AsList();
    }

    public async Task<List<PayMatrixModel>> GetAll()
    {
        await using var connection = OpenConnection();
        return (await connection.QueryAsync<PayMatrixModel>($"SELECT {Columns} FROM payroll.fn_get_pay_matrix()" )).AsList();
    }

    public async Task<PayMatrixModel?> Get(long id)
    {
        await using var connection = OpenConnection();
        return await connection.QuerySingleOrDefaultAsync<PayMatrixModel>($"SELECT {Columns} FROM payroll.fn_get_pay_matrix_by_id(@id)", new { id });
    }

    public async Task<long> Create(PayMatrixModel model)
    {
        await using var connection = OpenConnection();
        return await connection.ExecuteScalarAsync<long>("SELECT payroll.fn_add_next_pay_matrix(@LevelCode, @CellNo, @SanctionedAmount, CAST(@EffectiveFrom AS date), CAST(@EffectiveTo AS date))", model);
    }

    public async Task<long> Revise(long id, PayMatrixRevisionRequest request)
    {
        await using var connection = OpenConnection();
        return await connection.ExecuteScalarAsync<long>("SELECT payroll.fn_revise_pay_matrix(@id, @NewAmount, CAST(@NewEffectiveFrom AS date))", new { id, request.NewAmount, request.NewEffectiveFrom });
    }
}
