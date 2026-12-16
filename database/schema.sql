-- ============================================================================
-- Base de Datos: CosturaTaller (Microsoft SQL Server)
-- Proyecto: Taller Costura (G:\costura\Costuraprogram)
-- Incluye:
--   - Autenticación con Google OAuth (GoogleSub, Email, FotoUrl, SesionesOAuth)
--   - Almacenamiento de imágenes de pedidos (VARBINARY(MAX) y/o URL externa)
--   - Entidades del taller: Talleres, Clientes, Pedidos, Insumos, Movimientos,
--     Agenda y Auditoria (alineado a firestore.rules y storage.rules)
-- ============================================================================

IF DB_ID(N'CosturaTaller') IS NULL
BEGIN
    CREATE DATABASE [CosturaTaller];
END
GO

USE [CosturaTaller];
GO

-- 1. Usuarios (compatible con Google Sign-In y opcionalmente login local)
IF OBJECT_ID(N'dbo.Usuarios', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Usuarios (
        UsuarioId        UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Usuarios_Id DEFAULT NEWSEQUENTIALID(),
        GoogleSub        NVARCHAR(255)    NULL,
        Email            NVARCHAR(160)    NOT NULL,
        EmailVerificado  BIT              NOT NULL CONSTRAINT DF_Usuarios_EmailVerif DEFAULT (0),
        NombreCompleto   NVARCHAR(120)    NOT NULL CONSTRAINT DF_Usuarios_Nombre DEFAULT (N''),
        FotoUrl          NVARCHAR(500)    NULL,
        ProveedorAuth    NVARCHAR(20)     NOT NULL CONSTRAINT DF_Usuarios_Prov DEFAULT (N'google'),
        PasswordHash     NVARCHAR(255)    NULL,
        Activo           BIT              NOT NULL CONSTRAINT DF_Usuarios_Activo DEFAULT (1),
        UltimoAccesoUtc  DATETIME2(3)     NULL,
        CreadoUtc        DATETIME2(3)     NOT NULL CONSTRAINT DF_Usuarios_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc   DATETIME2(3)     NOT NULL CONSTRAINT DF_Usuarios_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Usuarios PRIMARY KEY CLUSTERED (UsuarioId),
        CONSTRAINT UQ_Usuarios_Email UNIQUE (Email),
        CONSTRAINT CK_Usuarios_Proveedor CHECK (ProveedorAuth IN (N'google', N'local', N'mixto'))
    );

    -- Índice único filtrado para GoogleSub (permite múltiples NULL si hay usuarios locales)
    CREATE UNIQUE NONCLUSTERED INDEX UX_Usuarios_GoogleSub
        ON dbo.Usuarios (GoogleSub)
        WHERE GoogleSub IS NOT NULL;
END
GO

-- 2. Sesiones OAuth / Refresh Tokens (Google Sign-In)
IF OBJECT_ID(N'dbo.SesionesOAuth', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.SesionesOAuth (
        SesionId          UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_SesionesOAuth_Id DEFAULT NEWSEQUENTIALID(),
        UsuarioId         UNIQUEIDENTIFIER NOT NULL,
        Proveedor         NVARCHAR(20)     NOT NULL CONSTRAINT DF_SesionesOAuth_Prov DEFAULT (N'google'),
        RefreshTokenHash  NVARCHAR(255)    NOT NULL,
        Dispositivo       NVARCHAR(160)    NULL,
        ExpiraUtc         DATETIME2(3)     NOT NULL,
        Revocada          BIT              NOT NULL CONSTRAINT DF_SesionesOAuth_Rev DEFAULT (0),
        CreadoUtc         DATETIME2(3)     NOT NULL CONSTRAINT DF_SesionesOAuth_Creado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_SesionesOAuth PRIMARY KEY CLUSTERED (SesionId),
        CONSTRAINT FK_SesionesOAuth_Usuarios FOREIGN KEY (UsuarioId) REFERENCES dbo.Usuarios(UsuarioId) ON DELETE CASCADE
    );

    CREATE NONCLUSTERED INDEX IX_SesionesOAuth_Usuario ON dbo.SesionesOAuth (UsuarioId, Revocada, ExpiraUtc);
END
GO

-- 3. Talleres (configuración raíz por usuario)
IF OBJECT_ID(N'dbo.Talleres', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Talleres (
        TallerId        UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Talleres_Id DEFAULT NEWSEQUENTIALID(),
        UsuarioId       UNIQUEIDENTIFIER NOT NULL,
        WorkshopName    NVARCHAR(120)    NOT NULL,
        OwnerName       NVARCHAR(120)    NOT NULL CONSTRAINT DF_Talleres_Owner DEFAULT (N''),
        Currency        NVARCHAR(10)     NOT NULL CONSTRAINT DF_Talleres_Currency DEFAULT (N'MXN'),
        TaxRatePercent  DECIMAL(5,2)     NOT NULL CONSTRAINT DF_Talleres_TaxRate DEFAULT (0),
        TaxLabel        NVARCHAR(20)     NOT NULL CONSTRAINT DF_Talleres_TaxLabel DEFAULT (N'IVA'),
        DefaultDueDays  INT              NOT NULL CONSTRAINT DF_Talleres_DueDays DEFAULT (7),
        Language        NVARCHAR(5)      NOT NULL CONSTRAINT DF_Talleres_Lang DEFAULT (N'es'),
        CreadoUtc       DATETIME2(3)     NOT NULL CONSTRAINT DF_Talleres_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc  DATETIME2(3)     NOT NULL CONSTRAINT DF_Talleres_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Talleres PRIMARY KEY CLUSTERED (TallerId),
        CONSTRAINT FK_Talleres_Usuarios FOREIGN KEY (UsuarioId) REFERENCES dbo.Usuarios(UsuarioId) ON DELETE CASCADE,
        CONSTRAINT CK_Talleres_TaxRate CHECK (TaxRatePercent >= 0 AND TaxRatePercent <= 100),
        CONSTRAINT CK_Talleres_DueDays CHECK (DefaultDueDays >= 1 AND DefaultDueDays <= 365),
        CONSTRAINT CK_Talleres_Language CHECK (Language IN (N'es', N'en', N'pt'))
    );

    CREATE NONCLUSTERED INDEX IX_Talleres_Usuario ON dbo.Talleres (UsuarioId);
END
GO

-- 4. Clientes
IF OBJECT_ID(N'dbo.Clientes', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Clientes (
        ClienteId          NVARCHAR(80)     NOT NULL,
        TallerId           UNIQUEIDENTIFIER NOT NULL,
        FullName           NVARCHAR(120)    NOT NULL,
        Phone              NVARCHAR(40)     NOT NULL CONSTRAINT DF_Clientes_Phone DEFAULT (N''),
        Email              NVARCHAR(160)    NOT NULL CONSTRAINT DF_Clientes_Email DEFAULT (N''),
        Address            NVARCHAR(300)    NOT NULL CONSTRAINT DF_Clientes_Address DEFAULT (N''),
        Notes              NVARCHAR(2000)   NOT NULL CONSTRAINT DF_Clientes_Notes DEFAULT (N''),
        PendingBalance     DECIMAL(12,2)    NOT NULL CONSTRAINT DF_Clientes_Balance DEFAULT (0),
        ActiveOrdersCount  INT              NOT NULL CONSTRAINT DF_Clientes_Orders DEFAULT (0),
        CreadoUtc          DATETIME2(3)     NOT NULL CONSTRAINT DF_Clientes_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc     DATETIME2(3)     NOT NULL CONSTRAINT DF_Clientes_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Clientes PRIMARY KEY CLUSTERED (ClienteId),
        CONSTRAINT FK_Clientes_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId) ON DELETE CASCADE,
        CONSTRAINT CK_Clientes_Balance CHECK (PendingBalance >= 0),
        CONSTRAINT CK_Clientes_Orders CHECK (ActiveOrdersCount >= 0)
    );

    CREATE NONCLUSTERED INDEX IX_Clientes_Taller ON dbo.Clientes (TallerId, FullName);
END
GO

-- 5. Pedidos
IF OBJECT_ID(N'dbo.Pedidos', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Pedidos (
        PedidoId       NVARCHAR(80)     NOT NULL,
        TallerId       UNIQUEIDENTIFIER NOT NULL,
        ClienteId      NVARCHAR(80)     NOT NULL,
        PieceName      NVARCHAR(160)    NOT NULL,
        GarmentType    NVARCHAR(20)     NOT NULL,
        CustomType     NVARCHAR(80)     NOT NULL CONSTRAINT DF_Pedidos_CustomType DEFAULT (N''),
        StyleName      NVARCHAR(80)     NOT NULL CONSTRAINT DF_Pedidos_StyleName DEFAULT (N''),
        Status         NVARCHAR(20)     NOT NULL CONSTRAINT DF_Pedidos_Status DEFAULT (N'pendiente'),
        Priority       NVARCHAR(20)     NOT NULL CONSTRAINT DF_Pedidos_Priority DEFAULT (N'normal'),
        EstimatedCost  DECIMAL(12,2)    NOT NULL CONSTRAINT DF_Pedidos_Cost DEFAULT (0),
        DepositPaid    DECIMAL(12,2)    NOT NULL CONSTRAINT DF_Pedidos_Deposit DEFAULT (0),
        DueDate        DATE             NOT NULL,
        DeliveryDate   DATE             NULL,
        MedidasJson    NVARCHAR(MAX)    NULL,
        PatronSvg      NVARCHAR(MAX)    NULL,
        Revision       INT              NOT NULL CONSTRAINT DF_Pedidos_Revision DEFAULT (1),
        CreadoUtc      DATETIME2(3)     NOT NULL CONSTRAINT DF_Pedidos_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc DATETIME2(3)     NOT NULL CONSTRAINT DF_Pedidos_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Pedidos PRIMARY KEY CLUSTERED (PedidoId),
        CONSTRAINT FK_Pedidos_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId),
        CONSTRAINT FK_Pedidos_Clientes FOREIGN KEY (ClienteId) REFERENCES dbo.Clientes(ClienteId) ON DELETE CASCADE,
        CONSTRAINT CK_Pedidos_GarmentType CHECK (GarmentType IN (N'camisa', N'pantalon', N'vestido', N'bolso', N'otro')),
        CONSTRAINT CK_Pedidos_Status CHECK (Status IN (N'pendiente', N'en_corte', N'en_confeccion', N'prueba_ajuste', N'terminado', N'entregado')),
        CONSTRAINT CK_Pedidos_Priority CHECK (Priority IN (N'normal', N'urgente', N'prioritaria')),
        CONSTRAINT CK_Pedidos_Cost CHECK (EstimatedCost >= 0),
        CONSTRAINT CK_Pedidos_Deposit CHECK (DepositPaid >= 0),
        CONSTRAINT CK_Pedidos_Revision CHECK (Revision >= 1)
    );

    CREATE NONCLUSTERED INDEX IX_Pedidos_Taller_Status ON dbo.Pedidos (TallerId, Status, DueDate);
    CREATE NONCLUSTERED INDEX IX_Pedidos_Cliente ON dbo.Pedidos (ClienteId);
END
GO

-- 6. Imágenes de Pedidos (hasta 4 por pedido; binario directo VARBINARY(MAX) y/o URL)
IF OBJECT_ID(N'dbo.ImagenesPedido', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ImagenesPedido (
        ImagenId          UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_ImagenesPedido_Id DEFAULT NEWSEQUENTIALID(),
        TallerId          UNIQUEIDENTIFIER NOT NULL,
        PedidoId          NVARCHAR(80)     NOT NULL,
        Orden             TINYINT          NOT NULL CONSTRAINT DF_ImagenesPedido_Orden DEFAULT (1),
        NombreArchivo     NVARCHAR(255)    NOT NULL,
        ContentType       NVARCHAR(50)     NOT NULL,
        TamanoBytes       INT              NOT NULL,
        ContenidoBinario  VARBINARY(MAX)   NULL,
        StorageUrl        NVARCHAR(500)    NULL,
        Sha256Hash        CHAR(64)         NULL,
        CreadoUtc         DATETIME2(3)     NOT NULL CONSTRAINT DF_ImagenesPedido_Creado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_ImagenesPedido PRIMARY KEY CLUSTERED (ImagenId),
        CONSTRAINT FK_ImagenesPedido_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId),
        CONSTRAINT FK_ImagenesPedido_Pedidos FOREIGN KEY (PedidoId) REFERENCES dbo.Pedidos(PedidoId) ON DELETE CASCADE,
        CONSTRAINT UQ_ImagenesPedido_Orden UNIQUE (PedidoId, Orden),
        CONSTRAINT CK_ImagenesPedido_Orden CHECK (Orden BETWEEN 1 AND 4),
        CONSTRAINT CK_ImagenesPedido_ContentType CHECK (ContentType IN (N'image/webp', N'image/jpeg', N'image/png')),
        CONSTRAINT CK_ImagenesPedido_Tamano CHECK (TamanoBytes > 0 AND TamanoBytes <= 5242880),
        CONSTRAINT CK_ImagenesPedido_Fuente CHECK (ContenidoBinario IS NOT NULL OR StorageUrl IS NOT NULL)
    );

    CREATE NONCLUSTERED INDEX IX_ImagenesPedido_Pedido ON dbo.ImagenesPedido (PedidoId, Orden);
END
GO

-- 7. Insumos (Inventario)
IF OBJECT_ID(N'dbo.Insumos', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Insumos (
        InsumoId       NVARCHAR(80)     NOT NULL,
        TallerId       UNIQUEIDENTIFIER NOT NULL,
        Code           NVARCHAR(60)     NULL,
        Name           NVARCHAR(120)    NOT NULL,
        Category       NVARCHAR(60)     NOT NULL,
        Unit           NVARCHAR(20)     NOT NULL,
        Stock          DECIMAL(12,3)    NOT NULL CONSTRAINT DF_Insumos_Stock DEFAULT (0),
        MinStock       DECIMAL(12,3)    NOT NULL CONSTRAINT DF_Insumos_MinStock DEFAULT (0),
        UnitCost       DECIMAL(12,2)    NOT NULL CONSTRAINT DF_Insumos_UnitCost DEFAULT (0),
        Supplier       NVARCHAR(160)    NOT NULL CONSTRAINT DF_Insumos_Supplier DEFAULT (N''),
        Notes          NVARCHAR(1000)   NOT NULL CONSTRAINT DF_Insumos_Notes DEFAULT (N''),
        CreadoUtc      DATETIME2(3)     NOT NULL CONSTRAINT DF_Insumos_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc DATETIME2(3)     NOT NULL CONSTRAINT DF_Insumos_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Insumos PRIMARY KEY CLUSTERED (InsumoId),
        CONSTRAINT FK_Insumos_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId) ON DELETE CASCADE,
        CONSTRAINT CK_Insumos_Unit CHECK (Unit IN (N'yarda', N'metro', N'unidad', N'cono', N'rollo', N'par', N'otro')),
        CONSTRAINT CK_Insumos_Stock CHECK (Stock >= -1000000 AND Stock <= 1000000),
        CONSTRAINT CK_Insumos_MinStock CHECK (MinStock >= 0),
        CONSTRAINT CK_Insumos_UnitCost CHECK (UnitCost >= 0)
    );

    CREATE NONCLUSTERED INDEX IX_Insumos_Taller ON dbo.Insumos (TallerId, Category, Name);
END
GO

-- 8. Movimientos (Kárdex inmutable)
IF OBJECT_ID(N'dbo.Movimientos', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Movimientos (
        MovimientoId  NVARCHAR(80)     NOT NULL,
        TallerId      UNIQUEIDENTIFIER NOT NULL,
        InsumoId      NVARCHAR(80)     NOT NULL,
        Kind          NVARCHAR(20)     NOT NULL,
        Delta         DECIMAL(12,3)    NOT NULL,
        Reason        NVARCHAR(200)    NOT NULL,
        CreadoUtc     DATETIME2(3)     NOT NULL CONSTRAINT DF_Movimientos_Creado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Movimientos PRIMARY KEY CLUSTERED (MovimientoId),
        CONSTRAINT FK_Movimientos_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId),
        CONSTRAINT FK_Movimientos_Insumos FOREIGN KEY (InsumoId) REFERENCES dbo.Insumos(InsumoId) ON DELETE CASCADE,
        CONSTRAINT CK_Movimientos_Kind CHECK (Kind IN (N'entrada', N'salida', N'devolucion', N'ajuste'))
    );

    CREATE NONCLUSTERED INDEX IX_Movimientos_Insumo ON dbo.Movimientos (InsumoId, CreadoUtc DESC);
END
GO

-- 9. Agenda (Recordatorios)
IF OBJECT_ID(N'dbo.Agenda', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Agenda (
        RecordatorioId NVARCHAR(80)     NOT NULL,
        TallerId       UNIQUEIDENTIFIER NOT NULL,
        Title          NVARCHAR(140)    NOT NULL,
        Description    NVARCHAR(1500)   NOT NULL CONSTRAINT DF_Agenda_Desc DEFAULT (N''),
        DueDate        DATE             NOT NULL,
        DueTime        TIME(0)          NULL,
        Priority       NVARCHAR(20)     NOT NULL CONSTRAINT DF_Agenda_Priority DEFAULT (N'normal'),
        Completed      BIT              NOT NULL CONSTRAINT DF_Agenda_Completed DEFAULT (0),
        CreadoUtc      DATETIME2(3)     NOT NULL CONSTRAINT DF_Agenda_Creado DEFAULT SYSUTCDATETIME(),
        ActualizadoUtc DATETIME2(3)     NOT NULL CONSTRAINT DF_Agenda_Actualizado DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Agenda PRIMARY KEY CLUSTERED (RecordatorioId),
        CONSTRAINT FK_Agenda_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId) ON DELETE CASCADE,
        CONSTRAINT CK_Agenda_Priority CHECK (Priority IN (N'normal', N'urgente', N'prioritaria'))
    );

    CREATE NONCLUSTERED INDEX IX_Agenda_Taller_Due ON dbo.Agenda (TallerId, Completed, DueDate);
END
GO

-- 10. Auditoría (Bitácora inmutable)
IF OBJECT_ID(N'dbo.Auditoria', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Auditoria (
        EventoId      BIGINT           IDENTITY(1,1) NOT NULL,
        TallerId      UNIQUEIDENTIFIER NOT NULL,
        UsuarioId     UNIQUEIDENTIFIER NULL,
        Action        NVARCHAR(80)     NOT NULL,
        EntityType    NVARCHAR(40)     NOT NULL,
        EntityId      NVARCHAR(120)    NOT NULL,
        DetalleJson   NVARCHAR(MAX)    NULL,
        TimestampUtc  DATETIME2(3)     NOT NULL CONSTRAINT DF_Auditoria_Ts DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Auditoria PRIMARY KEY CLUSTERED (EventoId),
        CONSTRAINT FK_Auditoria_Talleres FOREIGN KEY (TallerId) REFERENCES dbo.Talleres(TallerId) ON DELETE CASCADE
    );

    CREATE NONCLUSTERED INDEX IX_Auditoria_Taller_Ts ON dbo.Auditoria (TallerId, TimestampUtc DESC);
END
GO
